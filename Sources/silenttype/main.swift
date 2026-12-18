import Foundation
import SilentKit

/// `silenttype`: manage SilentType from the terminal, or run as an MCP server so Claude, ChatGPT
/// and other AI agents can manage it for you.
let args = Array(CommandLine.arguments.dropFirst())

func out(_ s: String) { print(s) }
func fail(_ s: String) -> Never {
    FileHandle.standardError.write(Data((s + "\n").utf8))
    exit(1)
}

let help = """
silenttype: manage SilentType from the terminal or an AI agent.

Vocabulary
  silenttype words                        list your words
  silenttype words add WORD [WORD...]     add words (quote multi-word names)
  silenttype words remove WORD [WORD...]
  silenttype fixes                        list fixes (heard -> write)
  silenttype fixes add "HEARD" "WRITE"
  silenttype fixes remove "HEARD"
  silenttype import FILE                  bulk add: one word per line, or "heard -> write"
                                          (use - to read from stdin)
Settings
  silenttype settings                     show all settings
  silenttype set KEY VALUE                e.g. silenttype set cleanup ollama
History
  silenttype history [N]                  last N dictations (default 20), as JSON
AI agents
  silenttype mcp                          run as an MCP server over stdio
  silenttype mcp-config                   print the config to add to Claude or ChatGPT
"""

func printJSON(_ value: Any) {
    if let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
       let s = String(data: data, encoding: .utf8) { out(s) }
}

func settingsJSON() -> [String: Any] {
    let data = (try? JSONEncoder().encode(Settings.load())) ?? Data()
    return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

switch args.first {
case nil, "help", "-h", "--help":
    out(help)

case "words":
    var v = Vocabulary.load()
    switch args.dropFirst().first {
    case nil: v.words.forEach { out($0) }
    case "add":
        let added = v.add(words: Array(args.dropFirst(2)))
        do { try v.save() } catch { fail("Couldn't save: \(error.localizedDescription)") }
        out("Added \(added.count) word(s).")
    case "remove":
        let removed = v.remove(words: Array(args.dropFirst(2)))
        do { try v.save() } catch { fail("Couldn't save: \(error.localizedDescription)") }
        out("Removed \(removed.count) word(s).")
    default: fail(help)
    }

case "fixes":
    var v = Vocabulary.load()
    switch args.dropFirst().first {
    case nil: v.replacements.forEach { out("\($0.heard) -> \($0.write)") }
    case "add":
        guard args.count == 4 else { fail("Usage: silenttype fixes add \"HEARD\" \"WRITE\"") }
        v.add(replacements: [.init(heard: args[2], write: args[3])])
        do { try v.save() } catch { fail("Couldn't save: \(error.localizedDescription)") }
        out("Saved: \(args[2]) -> \(args[3])")
    case "remove":
        let n = v.remove(heard: Array(args.dropFirst(2)))
        do { try v.save() } catch { fail("Couldn't save: \(error.localizedDescription)") }
        out("Removed \(n) fix(es).")
    default: fail(help)
    }

case "import":
    guard args.count == 2 else { fail("Usage: silenttype import FILE") }
    let text: String
    if args[1] == "-" {
        text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    } else {
        guard let t = try? String(contentsOfFile: args[1], encoding: .utf8) else { fail("Can't read \(args[1])") }
        text = t
    }
    var v = Vocabulary.load()
    let (w, f) = v.importText(text)
    do { try v.save() } catch { fail("Couldn't save: \(error.localizedDescription)") }
    out("Added \(w) word(s) and \(f) fix(es).")

case "settings":
    printJSON(settingsJSON())

case "set":
    guard args.count == 3 else { fail("Usage: silenttype set KEY VALUE") }
    var s = Settings.load()
    if let problem = s.set(args[1], to: args[2]) { fail(problem) }
    do { try s.save() } catch { fail("Couldn't save: \(error.localizedDescription)") }
    out("\(args[1]) = \(args[2])")

case "history":
    let n = args.count > 1 ? Int(args[1]) ?? 20 : 20
    let data = (try? {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(History.recent(limit: n))
    }()) ?? Data()
    out(String(decoding: data, as: UTF8.self))

case "mcp":
    MCPServer().run()

case "mcp-config":
    let path = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
    out("""
    Claude Desktop: add this to ~/Library/Application Support/Claude/claude_desktop_config.json
    {
      "mcpServers": {
        "silenttype": { "command": "\(path)", "args": ["mcp"] }
      }
    }

    Claude Code:   claude mcp add silenttype -- "\(path)" mcp
    Codex (OpenAI): codex mcp add silenttype -- "\(path)" mcp
    Any other MCP client: run "\(path)" with the argument "mcp" (stdio transport).
    """)

default:
    fail("Unknown command \(args[0]).\n\n" + help)
}
