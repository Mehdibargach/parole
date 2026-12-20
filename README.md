# Parole

**Hold fn, speak, let go: your words are typed wherever your cursor is.** In any app: Slack, Gmail, Notion, your code editor.

Parole is a free voice-dictation tool for the Mac, in the style of Wispr Flow, with one difference: **everything happens on your computer.** Your voice never goes to the cloud, there's no account, no subscription, and it works offline.

- ⚡ **Fast**: about 0.7 seconds between letting go of fn and the text appearing (Apple Silicon Mac).
- 🌍 **Multilingual**: speak English, French or about 100 other languages; it detects which one on its own.
- 🗂 **Nothing gets lost**: every dictation is saved in a searchable history. If a transcription fails, your audio is kept and one click turns it into text.

*"Parole" means "speech" in French.*

---

## How to use it

| You do | Parole does |
|--------|-------------|
| **Hold fn**, speak, let go | Types what you said |
| **Tap fn** once | Listens hands-free (for long dictations). Tap fn again to type it, **Esc** to cancel |
| Click the **microphone icon** in the menu bar | Shows your last dictations: one click copies one |
| Menu bar icon → **Open History…** | All your dictations by day, with search and a Copy button |

Your clipboard is restored after each paste, and fn + another key (fn + ←, fn + delete…) still works as a normal shortcut.

---

## Install (about 10 minutes)

**You need:** a Mac (Apple Silicon recommended: M1, M2, M3, M4…), about 2 GB of free space, and **administrator rights**. On a work computer, see [IT-REQUEST.md](IT-REQUEST.md).

1. Open the **Terminal** app and paste:
   ```bash
   git clone https://github.com/Mehdibargach/parole.git ~/parole && cd ~/parole && ./setup.sh
   ```
   The script installs what's needed, builds the speech engine and downloads the model (547 MB). If it stops and asks for something, do it, then run `./setup.sh` again: it picks up where it left off.

2. Three one-time clicks:
   - Open **Hammerspoon** (in Applications), click **Enable Accessibility** and turn it on. Tick **Launch Hammerspoon at login**.
   - **System Settings → Keyboard → "Press 🌐 key to" → Do Nothing.**
   - Hold fn and say something. When the Mac asks for the **microphone**, click **Allow**.

That's it.

### Settings

Your settings are in `~/.local/share/parole/config.lua`:

```lua
return {
  vocabulary = "Alex, Acme Corp, Kubernetes.",  -- names and words it should spell right
  languages  = "en,fr",                         -- the languages you speak ("" = any)
}
```

After a change: Hammerspoon icon → **Reload Config**.

---

## How it works (for the curious)

Parole connects three free, open-source tools:

| Role | Tool | In plain words |
|------|------|----------------|
| The ears | **[sox](https://sox.sourceforge.net)** | Records the microphone while you hold fn |
| The brain | **[whisper.cpp](https://github.com/ggml-org/whisper.cpp)** + the **Whisper large-v3-turbo** model (by OpenAI) | Turns your voice into text, on your Mac's graphics chip |
| The hands | **[Hammerspoon](https://www.hammerspoon.org)** | Watches the fn key, shows the "Listening…" bubble and pastes the text |

The model stays loaded in memory (a small local server, reachable only from your own Mac, which refuses any request coming from a web page) so each dictation only costs the transcription itself.

### Why it's fast

Out of the box, whisper.cpp would take about 1.3 s per dictation. Parole gets that down to 0.7 s with three tweaks:

1. **One pass instead of two.** To detect your language, whisper.cpp analyzes the audio once, throws that work away, then analyzes it again to transcribe. Parole's patch ([`whisper-parole.patch`](whisper-parole.patch)) reuses the first analysis.
2. **A window sized to what you said.** Whisper normally always reads a 30-second window. Parole gives it 15 seconds (more if you speak longer). Below that, short phrases turn into nonsense ("Hello Claude" became "Henoklod" in our tests), so it stops there.
3. **Detection limited to your languages.** On a one-second phrase, Whisper can hesitate (it once guessed Hungarian). With `languages = "en,fr"`, it only picks among the languages you actually speak.

### Where your data lives

Everything is in `~/.local/share/parole/` on your Mac:
- `history.jsonl`: your dictations, as plain text (one per line)
- `recordings/`: audio only for failed transcriptions, deleted once recovered
- `config.lua`: your settings

Nothing is ever sent over the internet.

---

## If it feels slow

- **Low Power Mode** (often switched on automatically when the battery is low) slows the graphics chip down, and Parole with it: about 4× slower. Plug in your Mac or turn it off in System Settings → Battery.
- The very first dictation after starting the Mac takes a few extra seconds while the model loads.

## Files in this repo

| File | What it is |
|------|------------|
| `setup.sh` | Installs everything (run once) |
| `install.sh` | Copies Parole into Hammerspoon and reloads it (run after editing `parole.lua`) |
| `parole.lua` | Parole itself: fn key, recording, transcription, paste, history, menu bar |
| `parole_history.html` | The History window |
| `whisper-parole.patch` | The whisper.cpp speed patch (applied to the version in `whisper-commit.txt`) |
| `IT-REQUEST.md` | A ready-to-send request for your IT team |

## License

[MIT](LICENSE): free to use, modify and share. Built on whisper.cpp (MIT), Hammerspoon (MIT), sox (GPL, installed separately via Homebrew) and the Whisper model (MIT, OpenAI).
