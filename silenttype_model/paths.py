"""Where each person's data lives. Shared model weights stay in the repo's models/; everything
learned from *you* (clips, phrases, personal models, settings) goes here.

Override with SILENTTYPE_HOME (tests use a temp dir so they never touch your real data)."""
import os
import sys

WINDOWS = sys.platform == "win32"
LINUX = sys.platform == "linux"
DESKTOP_TRAY = WINDOWS or LINUX

if WINDOWS:  # %APPDATA%\SilentType
    _DEFAULT_HOME = os.path.join(os.environ.get("APPDATA") or os.path.expanduser("~"), "SilentType")
elif LINUX:
    _DEFAULT_HOME = os.path.join(
        os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share")),
        "SilentType",
    )
else:
    _DEFAULT_HOME = os.path.expanduser("~/Library/Application Support/SilentType")
HOME = os.environ.get("SILENTTYPE_HOME") or _DEFAULT_HOME
PERSONAL_MODELS = os.path.join(HOME, "models")
PERSONAL_VSR = os.path.join(PERSONAL_MODELS, "vsr_face.pth")
PERSONAL_LM = os.path.join(PERSONAL_MODELS, "lm_phrasing.pth")

# The app bundle's launcher sets SILENTTYPE_APP=1: permissions then belong to "SilentType", not the terminal.
# On Windows nothing is granted per app, so the name only shows up in messages.
WHO = "SilentType" if os.environ.get("SILENTTYPE_APP") or DESKTOP_TRAY else "your terminal"
