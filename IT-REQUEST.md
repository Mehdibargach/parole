# Request to IT: install Parole (local voice dictation)

*Copy this message and send it to your IT team.*

---

**Subject:** Software request: Parole, a voice-dictation tool that runs 100% locally

Hi,

I'd like to use **Parole**, a free, open-source voice-dictation tool for the Mac: https://github.com/Mehdibargach/parole

**Why it's low-risk**
- **Fully local:** speech recognition runs on the Mac itself (whisper.cpp + OpenAI's Whisper model). **No audio and no text are sent over the internet**, and there's no account, no cloud service and no third-party data processor.
- **Open source (MIT license):** all the code can be reviewed. It's about 450 lines of Lua and one HTML page.
- Its only network service listens on `127.0.0.1` (local only), never on the network. It sends no CORS headers and rejects any request carrying a browser `Origin` header, so web pages can't use it; the model-swapping endpoint is disabled.
- It does **not** enable Hammerspoon's command-line interface (`hs.ipc`), so other programs can't drive Hammerspoon.
- The model download is verified against its official SHA-256 fingerprint.
- Dictations are stored as plain text in the user's home folder (`~/.local/share/parole/`).

**What needs to be installed (all open source)**
| Component | Source | Why |
|-----------|--------|-----|
| Hammerspoon | hammerspoon.org (signed and notarized by Apple; bundle ID `org.hammerspoon.Hammerspoon`, Team ID `VQCYSNZB89`) | Detects the fn key and pastes the text |
| sox, cmake | Homebrew | Microphone recording, building the engine |
| whisper.cpp (+ a short speed patch, included in the repo) | github.com/ggml-org/whisper.cpp | Speech-to-text engine, built on the machine |
| Whisper large-v3-turbo model (547 MB) | huggingface.co/ggerganov/whisper.cpp | Speech-to-text model |

**Permissions needed for Hammerspoon**
- **Accessibility:** to detect the fn key and paste the transcribed text into the active app.
- **Microphone:** to record while fn is held.

If you use an MDM (Jamf, Kandji…), these can be pre-approved with a PPPC profile for the bundle ID `org.hammerspoon.Hammerspoon`, Team ID `VQCYSNZB89` (Accessibility + Microphone).

Installation is one script (`setup.sh`), which can be reviewed in the repo. I'm happy to walk you through it.

Thanks!
