# Swoop 2.2

Swoop is a local Mac assistant in `~/Applications/Swoop.app`. It starts hidden behind the paper plane. There is no login item, persistent chat window, background listening or automatic screen sharing. The 240 × 36 point pill opens below the icon. Drag its empty surface to move it. Hide and reopen to return to the icon.

## Start here

| Control | What it does |
| --- | --- |
| Right Command + Shift + S | Open the pill for typing or refocus it. Global use needs Accessibility. |
| Escape, either Command + Shift + X or the upper-left × | Stop, clear and hide while the pill is open. With global shortcuts available, these keys also work from another app. |
| Space + S in the empty focused pill, or the mic button | Start the mic. Use again to finish early. |
| Space + E in the empty focused pill | Stop, clear and hide |
| Return | Submit typed input |
| Read an answer | Answers drop down in a box below the pill, up to 320 points tall. Scroll for more, or select text and press Command + C. Short action results stay in the pill. Longer results and errors use the box too. |
| Type again, use the shortcut again or hide the pill | Remove the answer. Nothing is saved. |
| Click the paper plane | Open or hide without the global shortcut |
| Right-click the plane or pill | Modes, Controls, sharing, permissions, Copy response, Read aloud and diagnostics |
| Click the three dots when a review is pending | Review one proposed action, inspect its target and choose Approve step or Cancel |

Either Shift key works. Left Command + Shift + S stays with the current app. If both Command keys are down, or if Swoop cannot identify the side, it leaves the shortcut alone. While hidden, Swoop ignores Escape and Command + Shift + X. There is no global Space shortcut. In the pill, Space combinations are disabled when the editor has a draft. Secure input, keyboard remapping and third-party shortcut tools can affect global shortcuts.

## Things to try

Start in **Auto**. These are command examples. App support depends on the current window, its accessibility labels and permissions.

| Try saying or typing | What happens |
| --- | --- |
| “Open Finder then move it left” | Swoop resolves the app, checks the front window and verifies its new position. |
| “Put Finder and Notes side by side” | Arrange both apps in four steps. Each needs a regular movable window. |
| “Restore window” | Return the last moved window to its earlier frame if it still matches. |
| “Scroll down then move the window to the right” | The first scroll can start while speech is still in progress. |
| “Click Documentation” or “Focus Search” | Match a unique labeled control in a Mac app or an accessible web page. |
| “New tab”, “Go back”, “Next tab”, “Zoom in” | Choose an enabled, uniquely named menu item. English menu titles are required. |
| “Visit example.org” or “Search the web for summer courses” | Open an HTTPS URL in the default browser. Searches use Google. Auto-approval can send the query online immediately. |
| “Type See you at six” | Insert text into an editable field after any required review. A selection will be replaced. The rest of a typing command is literal, including “then”. |
| “Explain selection” or “Rewrite selection more casually” | Read explicitly selected text. Rewrites replace the selection immediately with auto-approval on, or show a preview when it is off. |
| “Summarize this window” | Use accessible labels and visible static text, or a shared image if enabled. |
| “Highlight Zoom In” | Find a labeled control. Guide with an image can estimate a location visually. |
| “Ask how does a heat pump work?” | Send a question to the local Qwen model. Use Ask to keep every request conversational. |

**Modes** are available from the right-click menu. Auto handles commands and questions. Ask answers locally. Guide only highlights. Assist tries to match unmatched requests to labeled controls. Steps can ask Qwen to select a next action from the available list. A sequence supports up to 12 actions. The planner rechecks the window after each step and stops on repeated suggestions. Model-selected steps follow the same auto-approval setting as other supported actions. A press or scroll reports delivery, which does not establish the intended result. Stop prevents future steps and cannot undo work already performed.

## Controls and privacy

- **Auto-approve supported actions** is on in the installed copy. Right-click the paper plane and use **Controls** to change this when idle. It skips the review step for supported actions, including model-selected actions, launches, edits, links and searches. A mistaken interpretation can modify content or expose a query to an external website. Blocked targets and system permission prompts remain in effect. New preference profiles start with auto-approval off.
- **Quick actions** applies when auto-approval is off. It allows explicit scrolling, window moves, restoring the last move, certain built-in app launches and a small set of native navigation buttons to run directly. Turn off both settings to require review for every action. A proposal expires after 45 seconds. Check the entire preview, including the web destination, field or app path.
- **Stream voice commands** starts enabled. Parakeet can finish a request when speech ends. Only a stable initial move or scroll followed by “then” and a recognized next verb can run before the final transcript. This requires Quick actions or auto-approval. If the first clause changes, Swoop stops the rest. Disable streaming to finish by hand. The mic always stops after 30 seconds or when the pill loses focus. No wake word. Background speech can be misheard.
- **Keep models warm for 10 minutes** starts enabled. Opening the pill begins loading Qwen and Parakeet. Kokoro can also warm up when idle. Hiding clears prompts, transcripts, images, action history and proposals. Idle workers may stay in memory for up to ten minutes after use. Uncheck the setting or choose **Release model memory** to free them. Sleep and memory pressure also release idle models.
- **Share window once** applies to the next request. **Live view** tracks a single chosen window for up to ten minutes. A hollow cyan dot means one-shot sharing is queued. A solid dot means live view. Swoop refreshes the latest frame and OCR after a 1.25 second pause between captures. It uses the local model on demand. It captures no system audio. A different foreground app, different window, protected field, permission loss, sleep or hiding the pill stops live view. Right-click and choose **Stop live view** at any time. A window may contain sensitive material, including browser tabs and private pages. Swoop cannot detect every secret.
- **App access** uses macOS Accessibility, including browser trees exposed by the app. Open uses running apps and standard Applications folders. Password tools, Terminal, System Settings, authorization prompts, dialogs and recognized sensitive fields are excluded. There is no shell executor, arbitrary keystroke tool, clipboard-based insertion, raw coordinate click or automatic Return after typing. Recognized send, purchase, deletion, account, installation and authorization controls are blocked. A label cannot prove what a third-party control will do. Review unfamiliar actions carefully.
- **Model limits** include possible incorrect matches, missed labels and hallucinations. The planner can choose only numbered actions. Visual points can draw a highlight only. A model-produced rewrite requires a selection request. Turn off auto-approval to review the replacement first. Read aloud is opt-in and speaks up to 360 characters. The last plain text exchange can inform the next question. No background learning or long-term transcript history.

## Permissions

Right-click the paper plane and choose **Enable Right ⌘ ⇧ S…** or **Permissions → Accessibility** to grant Accessibility. Use **Permissions → Microphone** for speech and **Permissions → Screen Recording** for optional window images. Live view requires both Accessibility and Screen Recording. **Permissions → Full Disk Access…** opens System Settings for manual inspection. It does not grant or verify access. This broad permission is optional for the shortcut and can expose sensitive files. Use **Permissions → Recheck** after changing permissions. Opening an app by name and asking a typed question work without these grants.

When macOS requests a relaunch, quit Swoop and reopen `~/Applications/Swoop.app`. An existing permission entry can become stale after an ad-hoc signed rebuild. To keep permissions across later rebuilds, put the hash of a code signing certificate from `security find-identity -v -p codesigning` in `.local/signing-identity` before packaging. The first build signed that way still needs its permissions granted once. Check the current copy of Swoop in System Settings → Privacy & Security. Leave permissions for unrelated apps alone. The setup report reflects the standalone launch or last recheck, not an independent check of live speech or apps.

## Local runtime

- Native AppKit host built using Xcode. Speech uses FluidInference/FluidAudio 0.18.8 from GitHub with the TTS trait, pinned in Package.resolved. Parakeet EOU 120M uses 160 ms streaming chunks. Kokoro 82M uses the English af_heart voice. Both use Core ML on CPU to reduce initialization delays measured on this M1 Max.
- The Python 3.12 worker uses MLX on Metal, mlx-vlm and the mlx-community Qwen3.5-9B-MLX-4bit checkpoint. The runtime uses an isolated uv environment and its existing local Python interpreter. Keep the uv Python 3.12.12 installation in place. Runtime packages and hashes are pinned in uv.lock.
- Local model files and runtime live under `~/Library/Application Support/Swoop`. The installed app does not depend on this source folder. Model manifests in Manifests contain the revisions and Hub file hashes used for verification. The installer used only the approved Hugging Face projects, GitHub Swift dependency and PyPI dependencies.
- Workers use inherited pipes, offline Hugging Face settings and a macOS sandbox profile denying network access. The profile limits user-home reads and writes, allowing runtime files, scratch space and specific model caches. The Swift host owns user permissions. Its policy restricts actions independently of model responses. The profile is a defense in depth measure and relies on the macOS sandbox-exec tool. It does not sandbox the entire host or guarantee protection against a compromised OS.
- Prompts, transcripts, window images and action history are not intentionally saved to disk. The system may keep runtime caches. The setup report setup-check.json contains permission, shortcut, auto-approval and startup visibility flags. The report refreshes after an upgrade and when checking permission or shortcut availability. Test logs in .local contain generated fixtures.

## Verification and maintenance

Right-click **More → Check local models** to run generated speech through the command parser, time direct routing, test synthetic controls and planning, and read a generated image. This check uses no physical microphone, playback, live screen or app control.

```zsh
swift Tools/shortcut_conflicts.swift
swift test -c release --disable-automatic-resolution
Tools/package --skip-build
Tools/verify --staged
Tools/verify
```

The packaging step creates a signed staging copy under the Swoop runtime folder. The last command checks the installed copy. Both verification modes use existing local dependencies, validate model hashes, check the worker sandbox and run the generated fixtures. The optional executable flag `--check-shortcuts` tests an invisible interface with simulated events and placeholder voice callbacks. Run that separate check only when the regular menu bar app is quit and changing input focus is acceptable.

To remove Swoop, quit it, revoke its permissions and move the app and its Swoop Application Support folder to Trash. That support folder also contains models and backups. Keep the project to retain the source.
