import Foundation
import LipReader
import llama
import SilentKit

/// Development aid: SILENTTYPE_READ_TRIAL=<folder> tries ways of reading the saved clips and prints
/// how many words each gets right. Installs nothing. The readings are written to <folder>.
/// SILENTTYPE_READ_JUDGE=<gguf> also lets a language model pick among the readings.
enum ReadTrial {
    /// Several encoded views of one clip, read together by averaging what the decoder says.
    final class Views { let all: [EncodedClip]; init(_ all: [EncodedClip]) { self.all = all } }

    struct Together: LipNetwork {
        let network: CoreMLLipNetwork
        func encode(_ clip: MouthClip) throws -> EncodedClip { try network.encode(clip) }
        static func join(_ views: [EncodedClip]) -> EncodedClip {
            let n = Float(views.count)
            var ctc = views[0].ctc
            for v in views.dropFirst() { for i in ctc.indices { ctc[i] += v.ctc[i] } }
            for i in ctc.indices { ctc[i] /= n }
            return EncodedClip(frames: views[0].frames, vocab: views[0].vocab, ctc: ctc, memory: Views(views))
        }
        func nextToken(after prefixes: [[Int]], memory: EncodedClip) throws -> [[Float]] {
            guard let views = memory.memory as? Views else { return try network.nextToken(after: prefixes, memory: memory) }
            var sum: [[Float]] = []
            for v in views.all {
                let rows = try network.nextToken(after: prefixes, memory: v)
                if sum.isEmpty { sum = rows } else { for r in rows.indices { for i in rows[r].indices { sum[r][i] += rows[r][i] } } }
            }
            let n = Float(views.all.count)
            return sum.map { $0.map { $0 / n } }
        }
    }

    static func flipped(_ clip: MouthClip) -> MouthClip {
        let side = MouthClip.side
        var out = clip.pixels
        for row in 0..<(clip.frameCount * side) {
            for x in 0..<side { out[row * side + x] = clip.pixels[row * side + side - 1 - x] }
        }
        return MouthClip(pixels: out, frameCount: clip.frameCount)
    }

    struct Reading: Codable { var text: String; var score: Float }
    struct Row: Codable { var id: String; var label: String; var heldOut: Bool; var before: String; var readings: [String: [Reading]] }

    static func run(to path: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let folder = DictationEngine.lipModelFolder(), let general = try? CoreMLLipNetwork(folder: folder),
              let pieces = PieceEncoder(tokens: general.tokens) else { print("no lip model"); return }
        let tuned = DictationEngine.personalFolder().flatMap { try? CoreMLLipNetwork(folder: folder, personalEncoder: $0) }
        let all = ClipStore.all().filter { $0.readable && $0.practice != true && $0.frameCount <= 512 }
        let terms = Vocabulary.load().allTerms.compactMap { pieces.encode($0) }
        print("clips \(all.count), held out \(all.filter(\.heldOut).count), vocabulary \(terms.count), tuned model \(tuned != nil)")

        var totals: [String: [Bool: [Double]]] = [:]
        // Written after every clip, so a stopped run carries on where it was.
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let file = URL(fileURLWithPath: path + "/readings.json")
        var rows = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Row].self, from: $0) } ?? []
        for row in rows {
            for (name, found) in row.readings {
                totals[name, default: [:]][row.heldOut, default: []].append(Learning.wordAccuracy(reference: row.label, hypothesis: found.first?.text ?? ""))
                totals[name + " (best of 20)", default: [:]][row.heldOut, default: []].append(found.map { Learning.wordAccuracy(reference: row.label, hypothesis: $0.text) }.max() ?? 0)
            }
        }
        let done = Set(rows.map(\.id))
        for (n, clip) in all.enumerated() where !done.contains(clip.id) {
            autoreleasepool {
                guard let frames = ClipStore.frames(clip), let input = ClipBuilder.clip(fromStored: frames, count: clip.frameCount) else { return }
                // Only sentences from before this one, and never the same sentence.
                let key = PieceEncoder.normalise(clip.label)
                var habits = WritingHabits(eos: general.tokens.eos), words = WritingHabits(eos: general.tokens.eos)
                for old in all[..<n] where PieceEncoder.normalise(old.label) != key {
                    if let p = pieces.encode(old.label) { habits.learn(p) }
                }
                for t in terms { habits.learn(word: t); words.learn(word: t) }

                var row = Row(id: clip.id, label: clip.label, heldOut: clip.heldOut, before: n > 0 ? all[n - 1].label : "", readings: [:])
                func read(_ name: String, _ net: CoreMLLipNetwork, _ encoded: EncodedClip, _ change: (inout BeamSearch.Options) -> Void) {
                    var o = BeamSearch.Options()
                    o.maxTokens = 95
                    o.results = 20
                    change(&o)
                    let found = (try? BeamSearch(network: Together(network: net), tokens: net.tokens, options: o).run(encoded)) ?? []
                    row.readings[name] = found.map { Reading(text: $0.text, score: $0.score) }
                    totals[name, default: [:]][clip.heldOut, default: []].append(Learning.wordAccuracy(reference: clip.label, hypothesis: found.first?.text ?? ""))
                    let oracle = found.map { Learning.wordAccuracy(reference: clip.label, hypothesis: $0.text) }.max() ?? 0
                    totals[name + " (best of 20)", default: [:]][clip.heldOut, default: []].append(oracle)
                }
                guard let g = try? general.encode(input), let gf = try? general.encode(flipped(input)) else { return }
                read("general", general, g) { _ in }
                read("general+flip", general, Together.join([g, gf])) { _ in }
                read("general ctc.3", general, g) { $0.ctcWeight = 0.3 }
                read("general words.1", general, g) { $0.habits = words; $0.habitWeight = 0.1 }
                for w: Float in [0.1, 0.2, 0.35, 0.5] {
                    read("general habits\(w)", general, g) { $0.habits = habits; $0.habitWeight = w }
                }
                read("general+flip habits.2", general, Together.join([g, gf])) { $0.habits = habits; $0.habitWeight = 0.2 }
                // The tuned model has learned from the other clips, so only these are fair.
                if clip.heldOut, let tuned, let t = try? tuned.encode(input), let tf = try? tuned.encode(flipped(input)) {
                    read("tuned", tuned, t) { _ in }
                    read("tuned+flip", tuned, Together.join([t, tf])) { _ in }
                    read("tuned+general", tuned, Together.join([t, g])) { _ in }
                    read("tuned ctc.3", tuned, t) { $0.ctcWeight = 0.3 }
                    for w: Float in [0.1, 0.2, 0.35, 0.5] { read("tuned habits\(w)", tuned, t) { $0.habits = habits; $0.habitWeight = w } }
                    read("tuned+flip habits.2", tuned, Together.join([t, tf])) { $0.habits = habits; $0.habitWeight = 0.2 }
                    read("tuned+flip+general habits.2", tuned, Together.join([t, tf, g])) { $0.habits = habits; $0.habitWeight = 0.2 }
                }
                rows.append(row)
                try? JSONEncoder().encode(rows).write(to: file, options: .atomic)
                if n % 10 == 9 { print("\(n + 1) of \(all.count)") }
            }
        }
        for name in totals.keys.sorted() {
            let held = totals[name]?[true] ?? [], rest = totals[name]?[false] ?? []
            func mean(_ x: [Double]) -> Double { x.isEmpty ? 0 : 100 * x.reduce(0, +) / Double(x.count) }
            print(String(format: "%5.1f%% held out (%d)  %5.1f%% all (%d)  ", mean(held), held.count, mean(held + rest), held.count + rest.count) + name)
        }
    }

    /// Scores every reading in <folder>/readings.json with a language model, for picking between them.
    static func judge(folder: String, model path: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: folder + "/readings.json")),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { print("no readings"); return }
        llama_backend_init()
        var mp = llama_model_default_params(); mp.n_gpu_layers = 99
        guard let model = llama_model_load_from_file(path, mp) else { print("can't load model"); return }
        var cp = llama_context_default_params(); cp.n_ctx = 1024; cp.n_batch = 1024
        guard let context = llama_init_from_model(model, cp) else { print("no context"); return }
        let vocab = llama_model_get_vocab(model)
        let size = Int(llama_vocab_n_tokens(vocab))
        func tokenize(_ s: String) -> [llama_token] {
            var t = [llama_token](repeating: 0, count: s.utf8.count + 16)
            let n = llama_tokenize(vocab, s, Int32(s.utf8.count), &t, Int32(t.count), true, false)
            return Array(t.prefix(max(0, Int(n))))
        }
        func score(_ lead: String, _ text: String) -> Float {
            let head = tokenize(lead).count, ids = tokenize(lead + text + ".\n")
            var batch = llama_batch_init(Int32(ids.count), 0, 1)
            defer { llama_batch_free(batch) }
            batch.n_tokens = Int32(ids.count)
            for i in ids.indices {
                batch.token[i] = ids[i]; batch.pos[i] = Int32(i); batch.n_seq_id[i] = 1; batch.seq_id[i]![0] = 0; batch.logits[i] = 1
            }
            llama_memory_clear(llama_get_memory(context), true)
            guard llama_decode(context, batch) == 0 else { return -.infinity }
            var sum: Float = 0
            for i in max(1, head)..<max(max(1, head), ids.count) {
                guard let row = llama_get_logits_ith(context, Int32(i - 1)) else { continue }
                var top = -Float.infinity
                for k in 0..<size { top = max(top, row[k]) }
                var z: Float = 0
                for k in 0..<size { z += exp(row[k] - top) }
                sum += row[Int(ids[i])] - top - log(z)
            }
            return sum
        }
        var cache: [String: Float] = [:]
        var out: [String: [String: Float]] = [:]
        for (n, row) in rows.enumerated() {
            for text in Set(row.readings.values.flatMap { $0.map(\.text) }) {
                let lead = "A short message someone dictated:\n"
                let said = text.prefix(1).uppercased() + text.dropFirst()
                let s = cache[text] ?? score(lead, said)
                cache[text] = s
                out[row.id, default: [:]][text] = s
            }
            if n % 20 == 19 { print("judged \(n + 1) of \(rows.count)") }
        }
        try? JSONEncoder().encode(out).write(to: URL(fileURLWithPath: folder + "/judge-" + URL(fileURLWithPath: path).lastPathComponent + ".json"))
        print("done")
        exit(0)
    }
}
