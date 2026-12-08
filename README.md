# ReadAlong

A personal teleprompter for iPhone that follows your voice and floats over other apps
(Camera, TikTok, Instagram) using Picture in Picture. Native Swift and SwiftUI, iOS 17+.

## What it does

1. Saves your scripts on the phone (SwiftData). Optional iCloud sync, see below.
2. Listens with Apple's speech recognizer (offline when the phone supports it) and scrolls as you talk.
3. Highlights the word you are on, dims what you already said, and waits when you pause.
4. **Float** turns the prompter into a floating window that stays on top while you record in another app.
5. Tap a word to jump to it, move a line up or down, pause and resume (also from the floating window's play button).
6. Fixed speed mode, text size, and mirror mode for glass rigs.

## Run it on your iPhone

1. `git clone` this repo and open `ReadAlong.xcodeproj` in Xcode 16 or newer.
2. Click the **ReadAlong** target, then **Signing & Capabilities**.
3. Pick your **Team** (your Apple ID). If Xcode says the bundle identifier is taken, change
   `com.accoladecreative.readalong` to something unique.
4. Plug in your iPhone, choose it as the run destination, press **Run** (Cmd R).
5. First time only: on the phone go to Settings, General, VPN & Device Management and trust your
   developer certificate. Developer Mode must be on (Settings, Privacy & Security).

With a free Apple ID the app works for 7 days; press Run again to renew. With a paid developer
account it lasts a year.

## Optional: iCloud sync for scripts

Needs a paid Apple Developer account (free accounts can't use iCloud).

1. Signing & Capabilities, **+ Capability**, add **iCloud**, tick **CloudKit**, add a container
   such as `iCloud.com.accoladecreative.readalong`.
2. **+ Capability**, add **Background Modes**, tick **Remote notifications**
   (Audio is already on through `ReadAlong-Info.plist`).
3. Run again. Scripts sync between devices signed into the same iCloud account. No code change needed.

## First test (please report back)

1. Create a script, tap **Prompt**, allow Microphone and Speech Recognition.
2. Read a few lines out loud inside the app. The yellow word should follow you.
3. Tap **Float**, swipe home, open the **Camera** app, switch to video, start recording, and read.
4. Check three things:
   1. Does the floating window stay on top while recording?
   2. Does it keep following your voice while the Camera records?
   3. Does the recorded video have clean audio?
5. Repeat step 3 with TikTok or Instagram.

Tell me which pass and which fail, plus what the status line in the app says
("Listening", "Mic taken by another app", and so on).

## Project layout

| File | What it does |
| --- | --- |
| `ReadAlongApp.swift` | App entry, SwiftData container |
| `Script.swift` | Saved script model |
| `ScriptListView.swift` | Script list, add, delete |
| `ScriptEditorView.swift` | Edit a script, open the prompter |
| `PrompterView.swift` | Prompter screen and controls |
| `PrompterEngine.swift` | Words, current position, voice matching |
| `SpeechListener.swift` | Microphone and speech recognition, auto restart and recovery |
| `PrompterRenderer.swift` | Draws the script into video frames, Picture in Picture |

If the project ever refuses to open, `brew install xcodegen && xcodegen` regenerates it from `project.yml`.
