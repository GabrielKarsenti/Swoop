# Swoop 2.4

Swoop is a local Mac assistant in `~/Applications/Swoop.app`. It starts hidden behind the paper plane. There is no login item, persistent chat window, wake word or automatic screen sharing. The mic is off until you turn it on, and then stays on until you turn it off. The 240 × 36 point pill opens below the icon. Drag its empty surface to move it. Hide and reopen to return to the icon.

## Start here

| Control | What it does |
| --- | --- |
| Right Command + Shift + S | Open the pill for typing or refocus it. Global use needs Accessibility. |
| Escape, either Command + Shift + X or the upper-left × | Stop, clear and hide while the pill is open. With global shortcuts available, these keys also work from another app. While the mic is on beside another app, press Escape twice within a second. One Escape goes to that app. |
| Space + S in the empty focused pill, or the mic button | Turn the mic on. It stays on through as many requests as you like. Use again to turn it off, or say “stop listening”. |
| Say “stop” | Stop the current action. The mic stays on. |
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
| “Open Claude and write a prompt that says make the button blue” | Open Claude first, find the prompt box, then type your words as you say them. Pause and keep going. Say “scratch that”, “clean that up” or “stop typing”. Swoop never presses Return, so you send it. |
| “Write a prompt about a budget app” | Swoop writes it and puts it in the prompt box. |
| “Open Messages” | Open apps through Spotlight. Return is pressed only when Spotlight’s selected result is that app. Otherwise Swoop closes Spotlight and opens the app directly. |
| “Open my Canvas bookmark” | Find a bookmark by name in the browser’s Bookmarks menu. |
| “How much usage do I have left in Claude?” | Work out which page has the answer, open it in the browser, read it and tell you. Battery, storage, time and macOS version are answered on the spot. |
| “When I ask that, go to example.org” | Teach Swoop where an answer lives. It also remembers pages that worked. |
| “Learn that” | After a request fails and you find wording that works, link the two. |
| “Open Finder then move it left” | Swoop resolves the app, checks the front window and verifies its new position. |
| “Put Finder and Notes side by side” | Arrange both apps in four steps. Each needs a regular movable window. |
| “Restore window” | Return the last moved window to its earlier frame if it still matches. |
| “Scroll down then move the window to the right” | The first scroll can start while speech is still in progress. |
| “Open Chrome and open my Gmail inbox” | Open common web apps by name: Gmail, Google Calendar, Drive, Docs, Sheets, Slides, Maps and Photos, YouTube, GitHub, LinkedIn, Reddit, Wikipedia, Netflix and Amazon. An installed app with that name wins. Swoop keeps using the browser already in front, or the one you name. |
| “Open Starred”, “Compose a new email”, “Play” | If a name is not an app or a known site, look for a matching control in the front app. It must share a word with your request. After an earlier step, Swoop waits up to six seconds for the page to load. |
| “Click Documentation” or “Focus Search” | Match a unique labeled control in a Mac app or an accessible web page. |
| “New tab”, “Go back”, “Next tab”, “Zoom in” | Choose an enabled, uniquely named menu item. English menu titles are required. |
| “Visit example.org” or “Search the web for summer courses” | Open an HTTPS URL in the default browser. Searches use Google. Auto-approval can send the query online immediately. |
| “Type See you at six” | Insert text into an editable field after any required review. A selection will be replaced. The rest of a typing command is literal, including “then”. |
| “Explain selection” or “Rewrite selection more casually” | Read explicitly selected text. Rewrites replace the selection immediately with auto-approval on, or show a preview when it is off. |
| “Summarize this window” | Use accessible labels and visible static text, or a shared image if enabled. |
| “Highlight Zoom In” | Find a labeled control. Guide with an image can estimate a location visually. |
| “What does this error mean?” or “What’s on my screen?” | Take one picture of the front window and answer from it. |
| “No, I meant open Gmail” | Run the correction now and use it whenever you repeat the original request. |
| “When I say inbox, open my Gmail inbox” | Save a shortcut. It also works as one step of a longer command. |
| “Next time use Safari”, “Remember that I use Fusion for CAD” | Save a lesson for later requests. |
| “What have you learned?”, “Forget that” | Show what is saved, or remove the last thing saved. |
| “Ask how does a heat pump work?” | Send a question to the local Qwen model. Use Ask to keep every request conversational. |

**Modes** are available from the right-click menu. Auto handles commands and questions. Ask answers locally. Guide only highlights. Assist tries to match unmatched requests to labeled controls. Steps can ask Qwen to select a next action from the available list. A sequence supports up to 12 actions. The planner rechecks the window after each step and stops on repeated suggestions. Model-selected steps follow the same auto-approval setting as other supported actions. A press or scroll reports delivery, which does not establish the intended result. Stop prevents future steps and cannot undo work already performed.

## Controls and privacy

- **Auto-approve supported actions** is on in the installed copy. Right-click the paper plane and use **Controls** to change this when idle. It skips the review step for supported actions, including model-selected actions, launches, edits, links and searches. A mistaken interpretation can modify content or expose a query to an external website. Blocked targets and system permission prompts remain in effect. New preference profiles start with auto-approval off.
- **Quick actions** applies when auto-approval is off. It allows explicit scrolling, window moves, restoring the last move, certain built-in app launches and a small set of native navigation buttons to run directly. Turn off both settings to require review for every action. A proposal expires after 45 seconds. Check the entire preview, including the web destination, field or app path.
- **Keep the mic on until I turn it off** starts enabled. Each pause ends a request, not the session. The mic keeps going while Swoop acts, answers and types, and when another app has the keyboard. It turns off when you press the mic, say “stop listening”, hide the pill, or the Mac sleeps. The pill shows what it hears. Speech that isn’t a request is ignored, but a TV or another person can still be misheard as a command, so turn the mic off when you’re done. In silence the speech model rests. Uncheck the setting to stop after one request.
- **Stream voice commands** starts enabled. Swoop can open an app, move a window or scroll before you finish the sentence, once the next step has begun. This requires Quick actions or auto-approval. If the first clause changes, Swoop stops the rest. Words you dictate are typed as you say them.
- **Open apps with Spotlight** starts enabled. It uses your Spotlight shortcut, or the system’s `spotlight:` link if that shortcut is off.
- **Find answers online** starts enabled. When the local model doesn’t know something that is private to you or changes daily, Swoop looks it up in your browser with your sign-ins instead of refusing. It opens a page it knows, a page you taught it, or a well-known site the model suggests. Otherwise it searches Google, which sends the question to Google. Questions about your own accounts (“my”, “do I have”) are never searched unless you ask for a search. Swoop reads the page with the local model. If the answer isn’t there, it can scroll and follow up to four links or page tabs on that site. It never presses buttons or types while looking. If the page asks you to sign in, you do that. Uncheck the setting to keep every question on this Mac.
- **Keep models warm for 10 minutes** starts enabled. Opening the pill begins loading Qwen and Parakeet. Kokoro can also warm up when idle. Hiding clears prompts, transcripts, images, action history and proposals. The text of the last request stays in memory for ten minutes so you can still correct it. Idle workers may stay in memory for up to ten minutes after use. Uncheck the setting or choose **Release model memory** to free them. Sleep and memory pressure also release idle models.
- **Look at my screen when needed** starts enabled and needs Screen Recording. Swoop takes one picture of the front window when you ask about the screen, when labels alone don’t identify a control, or for each step in Steps mode. The status says “Looking at” and the app’s name. Pictures go only to the local model, stay in memory and are never saved. Excluded apps and windows with a focused protected field are not captured. A control found only by looking at the picture is highlighted and always waits for your approval, even with auto-approval on.
- **Learning** keeps four lists in a Markdown note: shortcuts, which replace a phrase with a command; lessons, which go with each local model request; where to look, which pairs a question with the page that answered it; and still working on, which lists requests that failed and why. A request leaves that last list once it works. Voice and typing work the same way. Swoop saves what you say as feedback, the request it is about, pages that answered a question (without search text) and requests that failed. It refuses text that looks like a password, code or long number. Edit or delete any line in the note. A learned command passes the same checks and approvals as one you type, and it can never type text for you. Open the note from **More → What Swoop has learned…**. It starts in the Swoop support folder. To keep it in an Obsidian vault, quit Swoop, run the command below, then reopen it. A synced vault also syncs this note.

  ```zsh
  defaults write local.swoop.assistant learningNote "/path/to/vault/Swoop Learned.md"
  ```
- **Layouts.** Swoop starts with built-in guesses for where things sit in Claude, ChatGPT and Chrome, then remembers where each labeled control was the last time it worked. It uses that to look in the right place first and always checks the control’s label before pressing. Choose **More → Learn my apps’ layouts** to visit all three and learn them at once. Names and positions are kept in `layouts.json` in the Swoop support folder, never page contents.
- **Share window once** applies to the next request. **Live view** tracks a single chosen window for up to ten minutes. A hollow cyan dot means one-shot sharing is queued. A solid dot means live view. Swoop refreshes the latest frame and OCR after a 1.25 second pause between captures. It uses the local model on demand. It captures no system audio. A different foreground app, different window, protected field, permission loss, sleep or hiding the pill stops live view. Right-click and choose **Stop live view** at any time. A window may contain sensitive material, including browser tabs and private pages. Swoop cannot detect every secret.
- **App access** uses macOS Accessibility, including browser trees exposed by the app. Open uses running apps and standard Applications folders. Password tools, Terminal, System Settings, authorization prompts, dialogs and recognized sensitive fields are excluded. There is no shell executor, arbitrary keystroke tool, clipboard-based insertion, raw coordinate click or automatic Return after typing. The keys Swoop sends are the text you dictate, and the ones that open, search, confirm and close Spotlight. Recognized send, purchase, deletion, account, installation and authorization controls are blocked. Google Chrome has wider access: Swoop can press any labeled control you name there. Buttons that send, submit, post, share, upload, remove or delete always wait for you to click Approve, even with auto-approval on. Paying, signing in, installing and granting permission stay blocked. A label cannot prove what a third-party control will do. Review unfamiliar actions carefully.
- **Model limits** include possible incorrect matches, missed labels and hallucinations. The planner can choose only numbered actions. A visual point can draw a highlight or suggest the control under it for your approval. It never clicks at raw coordinates. A model-produced rewrite requires a selection request. Turn off auto-approval to review the replacement first. Read aloud is opt-in and speaks up to 360 characters. The last plain text exchange can inform the next question. Swoop learns only from feedback you give it. The model itself is not retrained, and there is no transcript history.

## Permissions

Right-click the paper plane and choose **Enable Right ⌘ ⇧ S…** or **Permissions → Accessibility** to grant Accessibility. Use **Permissions → Microphone** for speech and **Permissions → Screen Recording** for optional window images. Live view requires both Accessibility and Screen Recording. **Permissions → Full Disk Access…** opens System Settings for manual inspection. It does not grant access. The check mark means Swoop can open a file only Full Disk Access allows. This broad permission is optional for the shortcut and can expose sensitive files. Use **Permissions → Recheck** after changing permissions. Opening an app by name and asking a typed question work without these grants.

When macOS requests a relaunch, quit Swoop and reopen `~/Applications/Swoop.app`.

**Keeping permissions across updates.** macOS ties permissions to the app's code signature. Put the hash of a certificate from `security find-identity -v -p codesigning` in `.local/signing-identity`, then package. The first build signed that way needs its permissions granted once. After that, install every update with:

```zsh
Tools/package && Tools/update
```

`Tools/package` stops if macOS would treat the build as a different app. `Tools/update` keeps the old version in Backups, compares permissions before and after, and restores the old version if any are missing. The report covers Accessibility, Microphone, Screen Recording, Input Monitoring, Full Disk Access and the global shortcut. macOS can still ask you to reconfirm Screen Recording from time to time.

Check the current copy of Swoop in System Settings → Privacy & Security. Leave permissions for unrelated apps alone. The setup report reflects the standalone launch or last recheck, not an independent check of live speech or apps.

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

To test real app control, quit Swoop and run its fixed live check. It asks a question, presses 7 in Calculator, reads it back from a picture of the window, opens Messages through Spotlight, then types a test line into a temporary TextEdit file and the ChatGPT app and removes it. Nothing is sent. Leave the Mac alone while it runs. Results go to `live-check.json` in the Swoop support folder.

```zsh
open -W -n ~/Applications/Swoop.app --args --check-live
```

`--check-browser` does the same in your own Chrome: Gmail, its Starred list, a question about the page, and your Claude usage. It saves only pass or fail for private pages, in `browser-check.json`. `--check-spotlight` opens TextEdit through Spotlight and records how long it took.

To remove Swoop, quit it, revoke its permissions and move the app and its Swoop Application Support folder to Trash. That support folder also contains models and backups. Keep the project to retain the source.

## Credits

Swoop is modeled on the behavior OpenAI describes for Skydive. No Skydive code was used or decompiled. These open-source projects were read for ideas, and no code was copied: [benson](https://github.com/kenveroworks/benson), [freefall](https://github.com/walidboulanouar/freefall), [wingsuit](https://github.com/loperdev/wingsuit), [open-skydive by Nexting-ai](https://github.com/Nexting-ai/open-skydive), [localdive](https://github.com/EschatiaLabs/localdive) and [open-skydive by Rikinshah787](https://github.com/Rikinshah787/open-skydive).
