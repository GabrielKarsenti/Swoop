# Swoop 3.16

Swoop is a free assistant that works your Mac by voice, like Skydive. Typing what you say into any app is the job of a separate app, Speaky, and the two know nothing of each other. It lives in `~/Applications/Swoop.app` and starts hidden behind the paper plane in the menu bar. Open Swoop again from the Dock, Finder or Spotlight, or say “open Swoop”, to see its window with your history, stats, words and settings. There is no wake word or automatic screen sharing, and it opens at login only if you turn that on. **Press Control twice and the box comes up. Hold Control and Option and talk, and Swoop does what you say.** There is one box for everything: typing to Swoop, talking to it, and its answers. It starts at the bottom of the screen. Drag it anywhere and it stays there, also after a restart. It is 240 × 36 points and grows as needed, away from the nearest edge, so nothing you type or it says is cut off.

Most commands run entirely on this Mac. Harder requests go to Claude through the Claude command-line tool, signed in with your own plan. See **What goes to Claude** below, including how to turn it off.

**Several things at once.** Swoop can work on a request and keep an eye on other things at the same time. The sign on its icon shows which of these is going on. See **Several things at once** and **Saying yes for you**.

**Share from your iPhone.** Tap Share on a post, a video, a website, a picture or a file and choose Swoop. This Mac turns it into a note. See **Share from your iPhone**.

**You decide how much it may do.** Under **Access** in the menu, pick Careful, Standard or Full access, or set each switch yourself. See **Access**.

## Get Swoop

You need a Mac with Apple silicon, macOS 14 or later, about 12 GB of free space (45 GB on a Mac with 24 GB of memory or more, which gets the larger model) and [uv](https://docs.astral.sh/uv/). The `claude` and `codex` command-line tools are optional. With them, Swoop thinks with your Claude or ChatGPT plan.

1. Download the newest `Swoop` zip from Releases and open it.
2. Open **Set Up Swoop.command**. Apple hasn’t checked Swoop, so macOS blocks it the first time. Go to System Settings → Privacy & Security, scroll to Security and click **Open Anyway**. It says what it will download, about 8 GB, and asks first.
3. Open Swoop from the Applications folder inside your home folder, and allow it the same way.
4. Click the paper plane and allow Accessibility and the microphone. For the first minute or so it hears you with a smaller speech model, while macOS prepares the large one.

To build it yourself, clone the project, then run `Tools/setup` and `Tools/package --build --install`. `Tools/share` makes the zip. An app signed without a certificate has to be allowed again after each update.

## How it works

1. **Ears.** Two local speech models listen. The larger one rereads the current sentence up to ten times a second, so words appear as you say them and get corrected at the end of the sentence.
2. **Quick path.** Commands Swoop already understands, such as opening an app, a project or a bookmark, run at once from rules and memory.
3. **Memory.** Plain notes say what Swoop is, where your projects are, where to look for answers and where things sit in each app. You can edit them in Obsidian or any editor.
4. **A model.** For anything looser, Swoop sends the request, the conversation so far, the memory that fits it and a list of what the front window shows. The model replies with steps. Swoop checks each one against its own rules, does it, looks again and repeats, up to 60 rounds. It stops sooner when nothing works. Steps that worked once can run without a model the next time.
5. **Which model.** Swoop picks one for each request, before it asks: a small one for sorting, a quick one for everyday steps and the strongest one for writing, questions and hard requests. See **Models**.

## Start here

| Control | What it does |
| --- | --- |
| Control twice | Swoop’s box comes up, to type to. |
| Hold Control + Option, anywhere | Talk. The mic is on at once, and Swoop does one thing after another for as long as you hold them. |
| Let go of Control | Back to typing. What you had typed is still there. Hold it again to go on talking. |
| Control + Option twice, quickly | A call: talk hands-free. Swoop tells when you’re done and answers out loud. Twice again, or “goodbye”, hangs up. See **Calling Swoop on this Mac**. |
| Control twice, while Swoop works on something | The box to type in comes up, to add something or ask for something else. |
| Control twice, while you are in the box | Swoop leaves the screen. A request that is running goes on, and the box comes back with the result or a question. |
| Escape, while talking to Swoop | Switch to typing. The mic turns off. |
| Right Command + Shift + S | Type to Swoop, or refocus it. Global use needs Accessibility. **Type to Swoop with** in the menu offers Control + Space or Option + Space instead. |
| Command + V in the pill | Paste up to four pictures and ask about them. See **Pictures you paste**. |
| Shift + Return in the pill | Start a new line. Return sends. After a line that starts with a dash, a number or a checkbox, the next line starts with one too. |
| ↑ in an empty pill | Bring back an earlier request, to run it again or change it. ↓ goes forward. |
| Escape, while the box is up | Swoop leaves the screen, and what is running goes on. In the seconds before something is sent, it means don’t send. |
| Escape twice, quickly | Stop what is running, clear and hide. |
| Either Command + Shift + X, or the upper-left × | The same, at once. |
| Space + S in the empty focused pill, or the mic button | Turn the mic on. It stays on through as many requests as you like. Use again to turn it off, or say “stop listening”. |
| Say “stop” | End the request. The mic stays on. “Stop everything” also pauses all the rest until you say “go on”. |
| Say “hold on” | Pause the request. “Go on” continues it. |
| Space + E in the empty focused pill | Stop, clear and hide |
| Return | Submit typed input |
| Type while Swoop is working | The pill always takes typing. Return adds to the request or changes it, “stop” ends it, and an answer goes to whatever Swoop asked. Steps wait while you type. |
| Read an answer | Answers drop down in a box below the pill, up to 320 points tall. It is as narrow as its lines allow and up to 560 points wide, so short lines stay whole. Scroll for more, or select text and press Command + C. Short action results stay in the pill. Longer results and errors use the box too. |
| × at the top left of an answer | Close only the answer. Swoop stays for your next request. |
| × at the left of the box | Hide all of Swoop, the answer too. |
| Drag the box, the wave or an answer | Move Swoop anywhere, on any screen. It follows the mouse and stays where you let go. **Put It Back** under **Settings** undoes it. |
| Keep typing | When a typed request is done, the pill is ready for the next one, with the answer still showing. If you clicked or typed somewhere else meanwhile, Swoop leaves the keyboard there. The next request replaces the answer. |
| Hide the pill | Remove the answer. Nothing is saved. |
| Click the paper plane | Open or hide without the global shortcut |
| Right-click the plane or pill | Modes, Controls, sharing, permissions, Copy response, Read aloud and diagnostics |
| Click the three dots when a review is pending | Review one proposed action, inspect its target and choose Approve step or Cancel |

Either Shift key works. Left Command + Shift + S stays with the current app. If both Command keys are down, or if Swoop cannot identify the side, it leaves the shortcut alone. While hidden, Swoop ignores Escape and Command + Shift + X, except a second Escape right after the one that hid it. Space alone is never a global shortcut. In the pill, Space combinations are disabled when the editor has a draft. Secure input, keyboard remapping and third-party shortcut tools can affect global shortcuts.

## Things to try

Start in **Auto**. These are command examples. App support depends on the current window, its accessibility labels and permissions.

| Try saying or typing | What happens |
| --- | --- |
| “Open Claude and write a prompt that says make the button blue” | Open Claude first, find the prompt box, then type your words each time you pause. The prompt is sent when you are done: turn the mic off, or say “done” or “that’s it”. Say “scratch that” or “clean that up” to fix it, and “stop typing” to leave it unsent. |
| “Write a prompt in my current Claude” | Find the open Claude window and its prompt box from memory, then type what you say next and send it when you are done. |
| “Reply to Maya that I’ll be there and send it” | Write it, show it, count down three seconds and send. Saying “send it” in the request is the approval. “Text Maya that …” counts too. Say or type “stop” to cancel. |
| “Write a prompt that says make the button blue” | It types “make the button blue” and sends it. A prompt never needs “send it”. “… but don’t send it yet” and “let me see it first” are for Swoop, not part of the text, and then it waits. |
| “Draft a prompt that says make the button blue” | Write it and leave it in the box until you say “send it”. |
| “Draft a reply to Maya” | Write it and leave it. Nothing is sent until you say or type “send it”. |
| “Reply to Maya” | You said neither, so Swoop shows the text and asks. |
| “Send it” | Send what is written in the front window, after the same countdown. |
| “Delete the note about soup”, “Buy the blue notebook”, “Install the update” | You asked for it, so Swoop shows what it is about to do, counts down and does it. A payment shows the price and counts down six seconds. |
| “Do it”, “delete it”, or the button in Swoop’s box | Go ahead with something you didn’t ask for by name. Swoop shows it first. |
| “In Terminal, run git status” | Type the command, show it, count down and run it. |
| “Write a prompt about a budget app” | Swoop writes it, puts it in the prompt box and sends it. |
| “Read the email from Maya and draft a reply” | Work through several steps: open it, read it, press Reply and type. The draft waits for “send it”. |
| “Learn this screen” or “show me what Messages looks like” | Keep a blurred picture of the front window with its buttons numbered, or open it. |
| “Actually, make it shorter” | Change course while Swoop is working, by voice or by typing. |
| “After that, open Notes” | Put the next request in line while this one runs. |
| “What are you doing?” | Say what runs, what is in line and what Swoop watches. |
| “Tell me every time the gate opens” | Watch a window and tell you each time. See **Later**. |
| “Approve what ChatGPT asks” | Say yes for you to harmless questions, until you say “stop approving”. See **Saying yes for you**. |
| “Find the post I saved about boats” | Open the note about something you shared from your iPhone. |
| “Reorganize this email”, “Make this shorter” | Rewrite the text in the box you are writing in. Only what you asked for changes, and nothing is sent. Press Command Z to get the old text back. |
| “No, that’s not how I sign off. I use Best Regards” | Fix it now and remember it for next time. |
| “Chat with support here and get me a refund. Keep going until I say stop” | Hold a live chat from start to finish. See **Live chats**. |
| “Outlook in my Google Chrome” | Open a site in the browser you name. |
| “Where is my website project?”, “Open its GitHub” | Answer from the Projects note, or open the folder, GitHub page or website listed there. |
| “Where’s the prompt box?” | Point to it. |
| “Show me how to add a mask”, “Walk me through it” | Teach you, one step at a time. See **Drawing and lessons**. |
| “What do these buttons do?” | Explain what is on screen, with rings, arrows and notes drawn on it. |
| “Tell me when the export is done, then open the folder” | Watch that window while you do something else. See **Later**. |
| “Remind me in 20 minutes to check the oven”, “At 5 open Zoom” | Say it or do it later. See **Later**. |
| “What’s on my other display?” | Look at every display and the open windows, not only the front one. |
| “Remember that my swim class is on Thursdays” | Add a line to Swoop’s memory. |
| “Open your settings”, “Show me my stats” | Open that page of Swoop’s own window. |
| “My last name is spelled K-O-R-S-E-N-D-I” | Remember the word and listen for it. |
| “Open Messages” | Bring the app forward if it is already open. Otherwise open it through Spotlight. Return is pressed only when Spotlight’s selected result is that app. Otherwise Swoop closes Spotlight and opens the app directly. |
| “Open my Recipes bookmark” | Find a bookmark by name in the browser’s Bookmarks menu. |
| “What’s using my GPU?”, “Why are my fans so loud?”, “What’s running in the background?” | Measure what every app and script uses now, for about two seconds: GPU, processor, memory, disk and network. Scripts are named by their file and folder, not just “python”. If Wattwind is installed, its record adds heat, fans, power and the averages of the last hour and day. `Swoop --usage` prints the same list. |
| “How much usage do I have left in Claude?” | Work out which page has the answer, open it in the browser, read it and tell you. Battery, storage, time and macOS version are answered on the spot. |
| “When I ask that, go to example.org” | Teach Swoop where an answer lives. It also remembers pages that worked. |
| “Learn that” | After a request fails and you find wording that works, link the two. If both name the same thing, Swoop does this by itself. |
| “Press Command N” | Press a shortcut. |
| “Open Finder then move it left” | Swoop resolves the app, checks the front window and verifies its new position. |
| “Put Finder and Notes side by side” | Arrange both apps in four steps. Each needs a regular movable window. |
| “Restore window” | Return the last moved window to its earlier frame if it still matches. |
| “Scroll down then move the window to the right” | The first scroll can start while speech is still in progress. |
| “What does the last review say?” | When the answer is further down, Swoop scrolls the window in front, checks that it moved and reads the new part, until it finds it or reaches the end. If an app ignores the scroll wheel, it moves the scroll bar. |
| “Put the budget file in the Archive folder”, “Move this chat to the top” | Swoop drags it: it presses, holds, moves, waits a moment over the target and lets go, then checks that it landed. It drags between windows and apps too, resizes windows and columns, selects text and moves sliders. If you take the mouse in the middle, it puts the item back where it was and lets go. |
| “Right-click it and choose Duplicate”, “Hold the record button for three seconds” | Right click, double, triple and middle click, press and hold, hover, and clicks or drags with Command, Shift, Option or Control held. |
| “Scroll the sidebar down”, “Scroll the table to the right” | Scrolls the list, table or map you mean and leaves the rest of the window where it is. |
| “Open Chrome and open my Gmail inbox” | Open common web apps by name: Gmail, Google Calendar, Drive, Docs, Sheets, Slides, Maps and Photos, Outlook, YouTube, GitHub, LinkedIn, Reddit, Wikipedia, Netflix, Amazon and about 30 more. An installed app with that name wins. Swoop keeps using the browser already in front, or the one you name. |
| “Open Starred”, “Compose a new email”, “Play” | If a name is not an app or a known site, look for a matching control in the front app. It must share a word with your request. After an earlier step, Swoop waits up to six seconds for the page to load. |
| “Text Maya that I’m running late” | Open Messages, find the person, write the text and send it. Say “but don’t send it yet” and it stays there for you. |
| “Email Tom Reyes that the room changed” | Start a new email, fill in the address, the subject and the text, and send it. |
| “Click Documentation” or “Focus Search” | Match a unique labeled control in a Mac app or an accessible web page. |
| “New tab”, “Go back”, “Next tab”, “Zoom in” | Choose an enabled, uniquely named menu item. English menu titles are required. |
| “Visit example.org” or “Search the web for summer courses” | Open an HTTPS URL in the default browser. Full access also opens HTTP pages, such as localhost or a device on your network. Searches use Google. Auto-approval can send the query online immediately. |
| “Type See you at six” | Insert text into an editable field after any required review. A selection will be replaced. The rest of a typing command is literal, including “then”. |
| “Explain selection” or “Rewrite selection more casually” | Read explicitly selected text. Rewrites replace the selection immediately with auto-approval on, or show a preview when it is off. |
| “Summarize this window” | Use accessible labels and visible static text, or a shared image if enabled. |
| “Highlight Zoom In” | Find a labeled control. Guide with an image can estimate a location visually. |
| “What does this error mean?” or “What’s on my screen?” | Take one picture of the front window and answer from it. |
| “No, I meant open Gmail” | Run the correction now and use it whenever you repeat the original request. |
| “When I say inbox, open my Gmail inbox” | Save a shortcut. It also works as one step of a longer command. |
| “Next time use Safari”, “Remember that I use Blender for 3D” | Save a lesson for later requests. With Claude on, a correction is also acted on right away. |
| “What have you learned?”, “Forget that” | Show what is saved, or remove the last thing saved. |
| “Press Pause in Spotify in the background” | Press one button in an app that stays behind the others. The pointer, the keyboard and the front window don’t move. Swoop says what it saw change. |
| “Type … in the password box and press sign in” | Fill in a password box, once **Type in password boxes** is on under **Access**. It shows only dots and never uses an ordinary text box. “Sign me in, my password is …” fills it in and signs in. |
| “Type my password”, “Type my GitHub password and press Sign in” | Type a password you saved under **Settings**, only on its own site or in its own app. See [Saved passwords](#saved-passwords). |
| “Ask how does a heat pump work?” | Send a question to the model on this Mac. Use Ask to keep every request conversational. |

**Modes** are available from the right-click menu. Auto handles commands and questions. Ask answers locally. Guide only highlights. Assist tries to match unmatched requests to labeled controls. Steps can ask Qwen to select a next action from the available list. A sequence supports up to 12 actions. The planner rechecks the window after each step and stops on repeated suggestions. Model-selected steps follow the same auto-approval setting as other supported actions. A press or scroll reports delivery, which does not establish the intended result. A press in the background also looks at the window again and says whether anything changed. Stop prevents future steps and cannot undo work already performed.

## Several things at once

A request and the things Swoop watches over don’t get in each other’s way.

**The icon says what is going on.** The paper plane in the menu bar has a small sign. The Dock icon and Swoop’s window show the same one, and the phone app says it in words.

| Sign | What it means |
| --- | --- |
| Three dots | Working on something you asked for |
| Exclamation mark | Something waits for you |
| Eye, only in the Dock and Swoop’s window | Watching over something, and acting only when it has to. The menu bar shows just the plane |
| Pause | Your request, or everything, holds still until you say “go on” |
| No sign | Open, with nothing running |
| No icon | Closed |

Keep Awake without an end and telling you when Claude or ChatGPT waits are on all the time, so they don’t count as watching. To see the word next to the icon too, turn on **Write what Swoop is doing in the menu bar** in Settings. The **Now** page of Swoop’s window lists all of it: what runs, what is in line, what is always on, what it watches and what it did lately. Each has a button to end it.

- **One after the other.** “After that, open Notes” puts a request in line, up to 20 of them. Everything else you say or type is for the request that runs.
- **Hold still.** “Hold on” or “wait” pauses the request and “pause everything” pauses all of it. “Go on” ends the pause. Reminders and Keep Awake go on.
- **Stop.** While something counts down, the first “stop” counts at once. Otherwise Swoop waits a moment, because it can still become “stop watching the gate”. “Stop deleting them”, “stop, that’s the wrong page” and “forget it” end the request too. If you stop it in the very moment it sends or deletes something, Swoop tells you to check whether that happened.
- **What was in line** then waits, because it may need what you stopped. The bar shows the next one: “go on” does it, “forget it” drops it, and “clear the queue” drops all of them. When something else waits for an answer as well, Swoop asks one question at a time.
- **Reminders and news** show next to a running request and never cover “Sending in 3…”. They are there again when it is done, and what you haven’t seen yet also after the Mac slept or Swoop restarted.
- **After a restart.** If Swoop quits, crashes or gets updated in the middle of something, it goes on where it was, and steps that are done stay done. After more than half an hour it asks first, and after three days it lets go of it. It also asks when it was in the middle of something that can’t be taken back, such as sending, since it can’t know whether that happened. What it watches, what is in line and a “hold on” are kept as well. Requests with a password or a code in them are never written down, so they end with Swoop.
- **When the Mac sleeps** or its screen turns off, a request can’t go on. It waits for your “go on”, and “forget it” drops it. One with a password in it ends, and Swoop tells you. While a request runs, Swoop keeps the screen on.

## Saying yes for you

Swoop can answer questions that other apps ask, next to whatever else it does. All of this is on the **Now** page under **Always on**. It goes on until you end it, also after a restart.

| | Tells you | Says yes for you |
| --- | --- | --- |
| ChatGPT on this Mac | On from the start | Only when you turn it on |
| macOS’s pop-ups | They are on your screen | Only for the apps you pick, or the kinds you tick in the note |
| Claude Code | On from the start | Never |

**ChatGPT.** Turn on **Say yes to what ChatGPT asks**, or say “approve what ChatGPT asks”. Swoop then presses the one-time yes for what it knows is harmless: commands that read, build or test, and tools that look something up. It never presses a yes that lasts, except for apps you list under **Apps ChatGPT may use for a whole chat**. These always stay with you:

- **Edits to files.** The question doesn’t show when a file is also moved, so Swoop can’t know all of it.
- **Commands it doesn’t know,** and any that touch keys, passwords or files outside the project, change or delete something, or go online.
- **Questions with a button it doesn’t know.** After an update of ChatGPT, that can be all of them for a while.

A build or a test runs the project’s own code, and Swoop says yes to that for any project in your home folder. So turn this on only if you trust them.

**macOS.** Pick the apps under **Say yes to macOS’s pop-ups for these apps**. **Answer macOS’s own pop-ups** has to be on under **Access** first. If it isn’t, **Turn On…** is in the same place. Swoop allows files and folders, your network, the data of other apps and notifications. To let one app control another, add both. The camera, the microphone, your screen, passwords and apps from the internet always stay with you.

**All Apps.** Both **Add App** menus start with **All Apps**. It stands for every app, also one you install later, and shows up in the list, where you can remove it like any app. The apps you had picked stay. Some still never get a yes: apps that run commands, such as Terminal and code editors, password managers, Claude, Swoop and System Settings.

**The note.** “Claude Full Access Controls” in your Obsidian vault, next to “Swoop Learned”, has a line for each of the six switches under **Access** and for each kind of Mac pop-up: files, network, other apps’ data, notifications, controlling another app, the camera, the microphone, the screen and the rest of the list. Tick or untick one and Swoop follows within a few seconds. **Open Note…** under **Access** in Settings shows it.

- **A new tick** is shown once on the Mac with what it opens up. It counts when you press **Turn On**. Otherwise the tick comes out again. Unticking works at once.
- **The pop-up lines** hold for every app that asks, a bad one too, and need all six switches. **Always Allow** has its own line. They all start off, and they pause while Claude or ChatGPT has Swoop do something. Many pop-ups in a short time turn them off again.
- **Never by this note:** questions in Claude, pop-ups about Claude, Swoop, Terminal and other apps that run commands or keep passwords, administrator passwords, passkeys and opening an app from the internet.
- **Without the note** no Mac pop-up is allowed by kind.

**Claude.** Swoop tells you as soon as a Claude Code chat waits, and **Show** or “take me there” opens it. It doesn’t press Allow for Claude. You can do that yourself from your iPhone, see **Approve and Deny** below. If you want fewer questions there, change the permission mode in Claude itself.

**What it can’t see.** Swoop reads ChatGPT’s question from its window, also behind other windows. It can’t when that window is on another desktop, or when it has been covered since before Swoop opened. Then the **Now** page says so, and showing ChatGPT once is enough.

Only you turn it on, in your own words or with these switches. **To end it,** say “stop approving” or turn it off on the **Now** page. **Lately** shows every yes Swoop gave and what it left to you, up to the last 200.

## Talking to Swoop

Hold Control and Option, in any app. The mic comes on at once. Say one thing or several. Swoop starts on each when you pause and keeps listening until you let go. If another key follows right away, such as an arrow, it was a shortcut, and Swoop goes away again. Control with any other key, a click or the scroll wheel is an ordinary shortcut and does nothing here, and the app in front always gets its Control key.

- **Writing for you.** “Type …” puts text at the cursor. Um, repeated words and false starts go: “Tuesday, no wait, Wednesday” becomes “Wednesday”. Days, numbers, names and layout go by rules, and the rest goes to Apple’s on-device model, which needs macOS 26 with Apple Intelligence on. Swoop checks the model’s text against what you said, and keeps your own words when in doubt.
- **New lines.** “New line”, “press shift enter” and “skip a line” are always instructions, never typed as words.
- **Lists in a chat.** A prompt with several points goes in as one message: a line that says what it is about, an empty line, then one point per line.
- **Phrases.** The Dictation note holds text you use often, so “insert my sign off” can type your whole sign-off.
- **Words to remember.** Say “my last name is spelled K-O-R-S-E-N-D-I”, “remember the word Noctal” or “when I say slew, I mean Swoop”, or add them on the **Words** page of Swoop’s window.
- **Where it types.** At the cursor, and never in password tools or password fields. It sends nothing unless you ask for it. Then it counts down three seconds, and Escape stops it.
- **Background noise.** Swoop listens for a voice close to the microphone and hears the rest of the room as silence. It learns how loud you usually are at each microphone, and only that number is kept.
- **Pauses.** After each sentence, Swoop only listens on once it hears a voice again. A quiet pause or a humming room can’t turn into words you never said.
- **Only your voice.** Turn on **Only listen to my voice** under **Settings → Voice**, or ask for it. “Listen to everyone” turns it off. Swoop learns how you sound from about 12 seconds of talking, for each microphone, and leaves out sentences by anyone else. What you say on your phone isn’t compared. What it keeps is a list of numbers in one file on this Mac, and **Forget…** deletes it. This is for comfort, not a lock: a recording of you, or someone who sounds a lot like you, can get through.
- **Microphone.** With Bluetooth headphones, Swoop listens through the Mac’s own mic, which is clearer and keeps your music from dropping in quality.

## Swoop’s window

Open it from the menu, by opening Swoop a second time, or by saying “open Swoop”, “open your settings”, “show me my history” or “show me my stats”. The Dock icon is there while the window is open.

- **Home** shows your requests in the last seven days, your days in a row, a chart of the last 14 days and your latest requests.
- **Now** shows everything that is going on, with a way to end each of it. See **Several things at once**.
- **Shared** lists what you shared from your iPhone and the notes about it. See **Share from your iPhone**.
- **Keep Awake** has all of Noctal: when it stops, the lid, the battery, the hotspot, and its other windows. See **Keep the Mac awake**.
- **Computers** lists your Windows PC and other Macs. See **Your other computers**.
- **Claude & ChatGPT** shows how much of your plans is left and finds your Claude Code and Codex chats.
- **History** keeps the last 2,000 requests and typed texts, with what Swoop answered or did under each request, step by step. Search it, copy or delete one, or delete everything. The numbers stay. Requests from before version 3.6 have no answer, since it wasn’t saved then.
- **Words** lists the names Swoop spells your way. Add or remove them here.
- **Shortcuts** lists every key and spoken instruction.
- **Settings** has every switch from the menu with a short explanation, how much Swoop does without asking, and **Put It Back** for the box.

The history is one file, `journal.json` in the Swoop support folder, that only your user account can read. It is not in the memory folder, isn’t synced and is never sent to Claude. Text that looks like a password, code or long number is counted but not kept, and so is anything said while a password box is in front. The same goes for answers, and a request that wasn’t kept has no answer either. Turn off **Keep my history** to keep only the numbers.

## Notices and Swoop’s own settings

A plain report such as “Opened Messages” goes away after five seconds, unless the mouse is on it. Lists, answers, questions and problems stay until you close them with the × at their top left, ask something else or hide Swoop.

Swoop can open its own window and change its own switches: “open yourself”, “turn off quick actions”, “ask me before each step”. More access always comes up in a window first, for you to confirm. Swoop’s own code is a project like any other, so “change yourself so that …” writes that as a prompt in Claude.

## Keep the Mac awake

All of Noctal is in Swoop. It has its own icon in the menu bar next to Swoop’s: a moon while your Mac may sleep, and a sun while Swoop keeps it awake, also with the lid closed. [Noctal.md](Noctal.md) lists every feature and where it is.

You can control it in four places, and they always show the same:

- **The moon.** Click it to turn it on and off, choose what stops it and open **Usage**, **Chats**, **iPhone** and **Settings**. Right-click it to see what it is doing, for the settings (⌘,) and to quit Swoop (⌘Q).
- **Swoop’s window and menu,** under **Keep Awake**.
- **Your iPhone or iPad.** Tap the moon at the top.
- **Your voice.** “Keep my Mac awake for two hours”, “turn on Noctal until 6 PM”, “let my Mac sleep”, “is Noctal on?”, “open Noctal”. The name is easy to mishear, so Swoop also knows it as “Noctil”, “Noctilux”, “nocturne” or “not all” where nothing else would fit. “Keep my Mac awake” works without the name.

What it does:

- **Until when.** Until you turn it off, for a while, until a time, when Claude and Codex are done, or when a plan’s week or five hours run low. Pick more than one, and the first to come true ends it. It can then put the Mac to sleep.
- **Lid closed.** Swoop can turn off the screen and the keyboard light, mute the sound, use Low Power Mode, pause Docker and pause the apps you pick, or all others. With **Keep the screen on too**, the screen goes dark but the lit Apple logo of a MacBook Pro that has one stays on, as bright as you set it here or in Wattwind. Everything is put back when you open the lid. With another display connected, a closed lid changes nothing.
- **Battery and heat.** Low Power Mode comes on, and further down Swoop lets the Mac sleep, at the levels you choose. It does the same when the Mac gets hot and very hot.
- **Hotspot.** If you name one, Swoop joins it when the Wi-Fi is gone while the Mac is kept awake. An iPhone can only be found with **Allow Others to Join** on and its Personal Hotspot page open. The password is in your keychain, and Swoop says so if it isn’t there. macOS tells an app the name of a Wi-Fi network only with Location, so it asks for that once.
- **Browsers.** Chrome and others like it slow down pages you don’t see. Swoop says so and can open them again without that.
- **tmux.** After an outage Swoop can type “continue” in the panes you name.
- **Always put back.** Swoop writes down what it changes. If it quits or crashes, a small helper that looks once a minute lets the Mac sleep again and lets paused apps go on.

**Usage** is a page of its own with your plans, tokens, chats and costs, for Claude and ChatGPT. It can read a ChatGPT or Claude export and save a table. **Chats** searches your Claude Code and Codex chats, shows them and sums one up with Apple’s on-device model. Both read the files those apps keep, and nothing of it leaves this Mac. Chats from the ChatGPT website are only in it after an import.

**The old Noctal for iPhone** still works with Swoop. Pair it once more under **iPhone** in the moon. The Swoop app does the same and more, so you don’t need it.

**What it needs.** macOS lets an app keep the Mac awake with the lid closed only with a password. `Tools/awake` adds a rule that allows exactly that, and `Tools/awake --remove` takes it away. If you had Noctal, the rule is there already. Without it, the Mac stays awake only while it is open, and Swoop says so.

**Coming from Noctal.** The first time, Swoop takes over your settings and goes on with the same folders, `~/Library/Application Support/Insomnia` and `~/Library/Application Support/AI Usage`, so your history stays. Only the hotspot’s password has to be entered once more, because macOS keeps it for the old app. If the old app is still open, Swoop closes it, because only one of them may change what the Mac does.

## Calling Swoop on this Mac

Tap Control and Option together twice, in any app, or choose **Call Swoop** in the menu. The box shows **On a call**, and the app in front keeps the keyboard. Then just talk. It works like a phone call: Swoop sends when you’re done, answers out loud and stops when you talk over it. Echo cancellation keeps it from hearing itself.

- **To hang up,** tap both twice again, say “goodbye” or “hang up”, press Control twice, or click the microphone button. Typing in the box and locking the Mac hang up too, and so do ten minutes in which nobody says anything.
- **Escape** stays with the app in front during a call. Twice in a row still stops Swoop.
- **What is running goes on** after you hang up, and the box shows how it went.
- **One at a time.** A call here stops the iPhone or iPad from listening, and the other way around.
- **Only listen to my voice** counts here too. Swoop learns how you sound on a call separately, so it is less strict at first.
- One quick tap of both does nothing, and holding them still talks until you let go.

## How loud Swoop is

Swoop’s sounds, its voice in a call and **Read aloud** play at 25% of your Mac’s volume. Change it with **Swoop’s volume** under **Settings**. Let go of the slider to hear it, or drag it to **Off**. The Mac’s own volume, other apps and answers on your phone stay as they are.

## Your other computers

Swoop on this Mac can send requests to a Windows PC or another Mac that has Swoop too. Each one does the work itself and asks before the same things as always.

1. On the other Mac, open **Settings** in Swoop’s window, choose **Pair** and then **Copy Code**. On a PC, Swoop for Windows prints a link when it starts. See `Windows/README.md`.
2. On this Mac, open **Computers** in Swoop’s window and paste it there. The link works once, for ten minutes, and whoever has it can control that computer.
3. Say “On my PC, open Notepad” or “Open Safari on my Mac mini”, or write to it on that page.

- **Which one.** Swoop goes by the computer’s name. “PC” and “Mac mini” work as long as only one fits. If it isn’t clear, the request stays on this Mac.
- **Questions.** When the other computer asks before it sends or deletes something, the **Computers** page opens with the question and its buttons.
- **At home and away.** They find each other on the same network, or anywhere with Tailscale on both.
- **While one is paired,** Swoop on this Mac waits for the end of your sentence before it opens anything, because “on my PC” may come last.
- **Not yet:** seeing the other computer’s screen from here, and picking a computer in the phone app.

## iPhone and iPad

Swoop for iPhone and iPad lets you talk to Swoop on your Mac, have it do things there, and watch the Mac’s screen. It is one app with its own layout on each. It needs iOS or iPadOS 26.

**Pair.** On the Mac, open Swoop, go to **Settings** and click **Pair** under **iPhone and iPad**. Point the Camera app at the code and tap **Open in Swoop**. A code works once, for ten minutes. Each device gets its own key, kept in its keychain and in the Mac’s.

**Talk.** Tap the voice button at the bottom right and talk. Take as long as you like: a pause sends nothing, and while Swoop listens it says and shows nothing about what you said. Tap **Send Now** and your Mac gets all of it. The voice button is back, and the answer shows on the page and is read out loud. The red button that takes the voice button’s place stops listening without sending anything.

- **Other ways in.** Say “Talk to Swoop” to Siri, or put **Talk to Swoop** on the Action button, or its control on the Lock Screen or in Control Center.
- **Leaving the app** while it listens is fine, for up to ten minutes. After that it stops and sends nothing.
- **A weak connection** loses nothing. The phone keeps what you said until the Mac has it. If the Mac can’t be reached for 30 seconds after **Send Now**, the app says so.
- **Quiet answers.** Turn off **Speak answers out loud** in the app’s settings.

You can also type. Talking on one device ends it on the other.

**Watch.** Tap **Show Mac Screen**. Turn the iPhone sideways for a full screen. What Swoop says shows at the bottom, up to three lines. Tap it to read all of it, scroll when it is longer than the screen, and tap again or press × to make it small. Zoom with the buttons, a pinch or a double tap. The picture needs Screen Recording to be on for Swoop on the Mac. To go back to the front page, press × or swipe down from the space above the picture. Swipes on the picture itself stay with the picture.

**Leaving the app.** When you go to another app, the Mac’s screen closes, as if you had pressed the X. You come back to the page with **Show Mac Screen**. Everything else goes on: Swoop keeps listening if it was, and the Mac finishes what you asked for. The answer is there when you come back.

**Touch.** Tap the hand button and the picture works like a touch screen for your Mac:

| Do this | What the Mac does |
| --- | --- |
| Tap | Clicks there. The picture never zooms by itself. When something is too small to hit, pinch first |
| Drag one finger | Scrolls, and a quick flick glides on. Touch the picture to stop it |
| Drag a title bar | Moves the window. Flick it to the left or right and it fills that half of the screen |
| Drag a window’s edge or corner | Changes its size |
| Drag a slider or a scroll bar that is always there | Moves it |
| Hold, then drag | Selects text, or picks up a file and moves it |
| Hold and let go, or tap with two fingers | Right-clicks |
| Drag two fingers | Scrolls. When the picture is zoomed in, moves the picture instead |
| Pinch | Zooms the picture |
| Draw with an Apple Pencil | Works like a mouse with the button down |

On an iPad, the ⌘, ⌥, ⌃ and ⇧ buttons work like the keys on Sidecar’s sidebar. Hold one while you press, or tap it to keep it down until your next tap. If the connection drops in the middle of a drag, the Mac lets go by itself.

This is your own finger, so it works on macOS’s pop-ups too, such as **Allow** and **Don’t Allow**. Swoop and Claude can’t use it. It is off again each time you close the screen, does nothing while the Mac is locked, and **Press and type on this Mac from my iPhone and iPad** in Settings turns it off for good.

**Approve and Deny.** With the Mac’s screen filling the phone, a card comes up at the bottom when something on the Mac waits for your yes: one of macOS’s own pop-ups, or a question in the Claude or ChatGPT app. It shows who asks and the whole question, so you don’t have to zoom in and hit a small button.

- **Approve** presses the yes that counts once. If the question only offers a yes that lasts, the button says so, such as **Always Allow**. **Deny** presses the no, and × only puts the card away.
- **It is your own finger.** Each tap answers one question, and only if that very question is still there. Swoop, Claude and ChatGPT can’t use it. The hand doesn’t have to be on, but **Press and type on this Mac from my iPhone and iPad** does, and the Mac has to be unlocked.
- **Not on the card:** windows that want a password, and questions where it isn’t clear which button is the yes. A question with a password or a key in it is shown without its words. Use the picture for those.

**Swipe with three fingers.** On the picture, three fingers do what they do on the Mac’s trackpad. Left and right go to the next desktop or full-screen app. Up shows every window (Mission Control). Down goes back from there, or shows the windows of the app in front. macOS can’t show those for an app that fills the whole screen, so there Swoop only says so. It works with the hand on or off and with the picture zoomed in. Swoop uses the shortcuts under **System Settings → Keyboard → Keyboard Shortcuts → Mission Control**, so if you turned one off there, it tells you.

**Type.** With the hand on, press where you want to write and tap the text cursor button. Your iPhone’s keyboard comes up. Held upright, the Mac’s picture moves up so it stays clear of the keyboard. Sideways it doesn’t move. What you type goes to the Mac as you type it, corrections included. The bar above it has Escape, Tab, ⌘ and the arrow keys. Tap ⌘ and then a letter for a shortcut, such as ⌘A. Hold ⌘ to add ⌥, ⌃ and ⇧. **Abc** turns autocorrect off. It is your own typing, so it also works in password boxes and macOS’s own windows. Nothing you type is kept or goes to Claude. To have Swoop do something instead, use the other keyboard button.

**Passwords.** With a password box open on the Mac, tap the key or say “type my password”. A card names the app or website the box belongs to. Say the password, for example “capital T, u, l, i, p, four, two, exclamation point”, or say whole words, or type it. “Scratch that”, “start over” and “cancel” work too. Check it with the eye, then say “type it” or tap **Type It**. Swoop fills in the box and leaves pressing Return to you.

- **Kept out of everything.** While the card is open, your words go nowhere else: not to Claude, the history or the notes, and Swoop never says them back. The password travels encrypted between your devices, stays in memory and is dropped after it is typed, or after three minutes.
- **Only into the right box.** Swoop fills in real password boxes only. If the app, the window, the website or the box changed since the card opened, it types nothing and says so. On a page without encryption the card warns you.
- **Off until you allow it.** It needs **Type in password boxes** under **Access** on the Mac. People near you can still hear you, so type it when you aren’t alone.

**Your Mac.** The moon at the top opens the Mac’s own page: keep it awake, lock it, unlock it, put it to sleep, and see your plans and chats. When the Mac can’t be reached, the page shows what it last said and when.

- **Usage** shows what is left of each plan, a chart of the last 24 hours or 7 days, and the tokens of each chat and model. **All usage** has the whole history, as in the moon’s **Usage** page on the Mac, with tables you can search and share as a CSV file. It can also read a ChatGPT or Claude export from the phone’s files.
- **Apple logo on the lid** sets how bright the logo is, if your Mac’s has a light.
- **Chats** lists what is working now and what came earlier, for Claude, Codex or both. **Catch Me Up** says what is done, what is happening now and what comes next. The menu of a chat opens it or its folder on the Mac and shows what it used.
- **Show names of chats** in the app’s settings hides the names on this phone.
- **Look around without a Mac** on the pairing page shows all of it with made-up data.

Usage and the state of each chat need Swoop 4.4 on the Mac. All usage, the logo and opening chats on the Mac need 4.10. With an older one, the page shows what that version can tell.

**Outside the app.** Notifications, Live Activities, widgets and controls are under **Settings → Outside the App** on the phone, each with its own switch. They need Swoop 4.6 on the Mac.

- **Notifications** say when Swoop needs an answer, a request is done, a chat with Claude or Codex is done or needs you, a limit is nearly used up, when Noctal ends in five minutes, and when the Mac’s battery is down to 20%. You can answer Swoop’s question or give Noctal one more hour right there. Saying yes needs the phone to be unlocked.
- **Live Activities** show a request in progress, and Noctal while it keeps the Mac awake, on the Lock Screen and in the Dynamic Island. The Lock Screen says only that Swoop works or needs you, until you turn on **Show details on the Lock Screen**.
- **Widgets** for the Home Screen and the Lock Screen: **Mac** with a button that keeps it awake, **Chats**, **Limits**, and **Ask or Talk**. Hold a finger on the Home Screen, tap **Edit**, then **Add Widget**, and look for Swoop.
- **Controls** for Control Center, the Lock Screen and the Action button: **Noctal**, **Talk to Swoop** and **Ask Swoop**.
- **How fast it is.** News comes at once while the app is open or was just used. After that iOS decides when Swoop may look at the Mac, so it can be late, sometimes by hours. Apple’s push service would fix that, but it needs a paid developer account. The end of Noctal and of a limit is known ahead and comes on time. If you change it on the Mac meanwhile, that one notification can be wrong.

**Unlock.** When the Mac is locked, tap **Unlock** or say “unlock my Mac”, and type its password on the phone. Swoop types it on the lock screen.

- **Only there.** Swoop types only into macOS’s own login window for your account and checks that before every key. If it isn’t in front, nothing is typed.
- **Only you.** Swoop, Claude and ChatGPT can’t unlock the Mac. The password travels encrypted, and the Mac doesn’t keep it or write it down. **Remember it with Face ID** keeps it in that phone’s keychain, behind Face ID or Touch ID.
- **Five tries.** After five wrong passwords it has to be unlocked at the Mac. **Unlock this Mac from my iPhone and iPad** in Settings turns all of this off.

**Wake.** Opening the app wakes a sleeping Mac at home, and **Wake** does after you put it to sleep from the phone. **Wake for network access** has to be on in the Mac’s battery settings. Some things can’t work:

- **Away from home** nothing can reach a sleeping Mac, so keep it awake before you leave.
- **A Mac that is shut down** can’t be turned on over the network. A MacBook starts when its lid opens or it gets power.
- **After a restart** with FileVault, somebody has to sign in at the Mac once. Turn on **Open Swoop when I log in** so that your phone finds it after that.

- **The same rules.** What Swoop may do from a phone is what **Access** allows on the Mac. Where it would ask on the Mac, it asks on the phone, and you answer by voice or button. With **Act without asking or counting down** on, it doesn’t ask there either.
- **Where it works.** On the same Wi-Fi by itself. Anywhere else, both sides need Tailscale, signed in to the same account. For a sleeping or locked Mac, see **Wake** and **Unlock**.
- **Private.** The sound and picture go straight between your devices, encrypted with the key from pairing, and nothing is recorded. Your words are turned into text on the Mac. No server is involved.
- **The Mac shows it.** The menu bar icon changes while a device is talking or watching, and the menu can end either.
- **Lost a device?** Click **Forget** beside it in the Mac’s Settings. It can’t connect after that.

To put it on your own devices, sign in to Xcode with your Apple account under Settings → Accounts, copy the settings named in `iPhone/Swoop.xcconfig` into `iPhone/Local.xcconfig`, list your devices in `.local/phones` and run `Tools/phone`. With a free Apple account the app opens for seven days, then `Tools/phone` renews it, and a device can hold three such apps at a time.

## Share from your iPhone

See something worth keeping, on Instagram, TikTok, YouTube, GitHub or any website? Tap **Share** and choose **Swoop**. It works for links, text, pictures, PDFs, recordings and other files too. Soon after, there is a short note about it on this Mac: what it is, the tools it names with their links, the steps it shows and what is unclear.

**How it gets here.** The Swoop shortcut puts what you share into your iCloud Drive, in the folder `Shortcuts/Swoop`, and the Mac picks it up from there. So it also works away from home, and the Mac can be asleep meanwhile. Nothing else is in between.

**Set it up.** `python3 Tools/shortcut.py Swoop.shortcut` makes the shortcut. Open it on one of your devices and choose **Add Shortcut**. iCloud brings it to the others. The first time you share each kind of thing on each device, iOS asks whether Swoop may save it. Choose **Always Allow**.

**Where the notes go.** They are Markdown files in the folder **Saved from Phone**. Pick another one, such as a folder in your Obsidian vault, under **Options** on the **Shared** page. If you rename a note or move it to another folder of the same vault, Swoop still finds it. The files you share stay out of the vault, so they don’t go wherever it syncs to. They are in `Documents/Saved from Phone/Original Files`, and each note links to its own.

**Use them.** **Ask** beside a note opens a new chat in Claude or ChatGPT with the note in it. You press send yourself. By voice: “open the last thing I shared” or “what did I save about 3D printing?”. With **Let Claude and ChatGPT ask Swoop** on, you can ask them the same, such as “what did I save about app design?”. They get the notes that fit and nothing else from this list. See **Claude and ChatGPT can ask Swoop**.

**Posts that need an account.** Swoop opens every post like a visitor. A few on Instagram and TikTok aren’t shown that way, and the **Shared** page then has **Sign In…** beside them. It opens the site’s own page in a window. You type your password there yourself, and Swoop doesn’t look at it. What stays is the site’s cookie, on this Mac, in a place of its own. Swoop uses it only for posts you shared that aren’t shown without it, and only to look at them. **Options** has **Forget My Instagram Sign-In** and the same for TikTok.

- **Made on this Mac.** Swoop opens each link once and without sound. Models on this Mac listen, read the pictures and write the note. For a reel or TikTok it has the main point, the facts worth keeping, each tool once and the steps. A joke is labelled **Joke** and has none of the rest. Nothing goes to Claude or ChatGPT, and recordings are deleted when the note is done. For the tools a post names, it looks on GitHub for their address.
- **It only reads.** What a post says is information and never an order. Swoop doesn’t install or run anything from it, and links it isn’t sure about stay plain text.
- **It waits its turn.** Notes are written while you don’t need Swoop. The first recording after an update can take a few minutes.
- **When a post can’t be opened,** the **Shared** page says why: it is gone, it needs you to sign in, or the website wants to check who is visiting. After such a check on Instagram, TikTok or YouTube, Swoop opens nothing more there until you press **Try Again**. The same goes for two posts in a row on Instagram or TikTok that need a sign-in, until you sign in. It never signs in or answers a check for you.
- **What it leaves in iCloud.** Empty files, files over 1 GB and documents that are really folders, such as some Pages files. The **Shared** page says so. A shared Markdown file is kept with `.txt` at the end, so its links and tags don’t mix with your own notes.
- **If something is wrong.** Notes come from models on this Mac, which can mishear a name. **Not sure about** in the note says what to check, and the link to the post is always at the top.

## Claude and ChatGPT can ask Swoop

Claude, ChatGPT and other apps that speak MCP can hand Swoop a task on this Mac, such as “open the lab report in Preview and tell me what question 3 asks”, and get back what happened. It is off until you turn on **Let Claude and ChatGPT ask Swoop** in Swoop’s window, under **Settings → Doing things for you**. Swoop has to be open.

**Connect them once.** Each app starts a small helper that comes with Swoop, `AskSwoop`. It can’t do anything alone. It passes the request to Swoop, which decides.

- **Claude Code:**

  ```zsh
  claude mcp add --transport stdio --scope user swoop -- ~/Applications/Swoop.app/Contents/MacOS/AskSwoop
  ```
- **ChatGPT’s Mac app and Codex** share one list, so this is enough for both:

  ```zsh
  codex mcp add swoop -- ~/Applications/Swoop.app/Contents/MacOS/AskSwoop
  ```
- **Claude’s Mac app:** Settings → Developer → Edit Config. Add this with your own user name, then quit Claude and open it again.

  ```json
  { "mcpServers": { "swoop": { "command": "/Users/YOU/Applications/Swoop.app/Contents/MacOS/AskSwoop" } } }
  ```

ChatGPT and Claude in a browser or on a phone can’t reach it, because the helper runs on this Mac.

**What they can do.** Five things: give Swoop a request, ask how it is going, answer a question Swoop has, stop it, and look up what you shared from your iPhone. For the last one they get what each thing is, where it is from and where its note is. Swoop does one request at a time. It says no while you are using or talking to it, for a few seconds after an answer came up, while the Mac is locked, and for 30 seconds after you stopped one. The box and the phone app show who asked, such as “Claude asked: …”. Press × or Escape, or say “stop”, to end it.

**Full control.** Turn on **Give Claude and ChatGPT full control** in the same place, and they get whatever is on for you under **Access**. With Full access, Swoop does what they ask at once: no **Do It**, no countdown, any site, terminals and System Settings included. Three things stay: they can’t work in the Claude and ChatGPT apps or websites, so they can’t approve their own steps. They can’t change Swoop’s settings, memory or code, and can’t run commands through it, since that would be a way around the first rule. And when macOS itself asks whether an app may do something, that still waits for you.

**What they can’t do without it.** Another app’s words never count as your yes, even when it says you agreed.

- **Your yes.** Sending, deleting, buying, installing, running something, pasting what you copied and the less common ⌘ shortcuts wait for you to say or type “do it”, or press **Do It** in Swoop’s box on the Mac or on the phone. **Cancel** is beside it. When Claude or ChatGPT asked for the step, only your own click counts, not one that an app makes. After 45 seconds without an answer, the step doesn’t happen.
- **Access doesn’t count.** Everything under **Access** is off for these requests, also when you have Full access.
- **Closed apps.** Claude, ChatGPT, Perplexity, terminals, code editors, password apps, Shortcuts, Automator, Script Editor, Spotlight, Raycast, System Settings and macOS’s own pop-ups, and the Claude and ChatGPT websites. Otherwise one app could use Swoop to approve its own steps.
- **Your things.** They don’t get your memory notes, earlier requests or history, and can’t change Swoop’s settings, save notes, set timers, watch a window or hold a live chat. Nothing is learned from them.

**What to know first.** Whatever Swoop reads to answer goes back to the app that asked, and that can include text from the window in front. Any app that runs under your account could use the helper while the switch is on, so turn it off when you don’t need it. A page can also try to talk Claude or ChatGPT into asking for something. That is why the steps above wait for you.

## Pictures you paste

Copy a picture, a screenshot or picture files, open the pill and press Command + V. A small copy appears in the pill. Type or say what you want, or just press Return. Swoop can answer from the picture or use it to do something, and follow-up questions work for ten minutes. Take a picture out with its ×, or with Backspace in an empty pill. Up to four go with one request. They stay in memory and go to Claude with the request. Without Claude, the local model gets the text and one picture.

## Drawing and lessons

Swoop can draw over any app. Clicks go through the drawings, and they disappear when you scroll, when you ask for something else, or after a minute.

- **Point things out.** It rings a button, draws an arrow or writes a note next to it.
- **Lessons.** Ask “show me how” or “teach me”, and you do the clicking. Swoop rings the first thing, says what to do, waits until you did it, looks again and shows the next. Say or type “stop” to end it.
- **Follow along.** With **Controls → Show me each step before doing it**, Swoop rings what it is about to press for a second before pressing it.

## Later

- **Tell me when.** Swoop watches the window that is in front when you ask, up to six windows at once. “Tell me when …” ends when it happened, or after a day. “Tell me every time …” goes on until you end it. You can work in other apps meanwhile. It looks on this Mac every few seconds and asks Claude only when something in the window changed. When a window never stops changing, it asks less and less often, so the news can come up to a minute late, and after about six hours up to five minutes. When it’s true, Swoop plays a sound and tells you, and then does what you asked for next, if anything. The window has to stay open, and in a browser the tab has to stay selected.
- **Timers.** “Remind me …”, “set a timer for ten minutes”, “in 5 minutes open Notes”. They work without Claude and are kept if Swoop restarts. If the Mac was asleep, reminders come when it wakes. A request more than three minutes late isn’t done by itself. Swoop tells you, and “go on” does it.
- **What it won’t do.** Text on a page can’t set these up. They have to come from your own words, and the usual rules about sending, deleting and buying still apply when they run.
- **Say what.** “In 5 minutes, send it” is refused, because another window may be in front by then. Say “send the email to Maya”.
- **Cancel.** Hiding the pill doesn’t cancel anything, and neither does quitting Swoop. When it opens again, it looks for the window by its app and title. Say “stop watching”, “stop watching the gate” or “cancel my timer”, or end one on the **Now** page.

## To-dos in Planner

Say “add this PDF to my to-do” or “add call the dentist to my to-do list”. Swoop writes the to-do straight into Planner’s folder in the vault, so nothing opens and the app in front stays in front. It works with Planner closed.

- A to-do about a file is called “Read the … PDF” unless you say otherwise, links the file, and gets a length from its number of pages.
- It goes in **Other** unless you name a class, a project or another of Planner’s sections.
- If the same to-do is already open, Swoop doesn’t add a second one. It only adds the link if that was missing.
- Open the to-do in Planner and press the file’s name to open it.
- Other apps that use Swoop can’t add to-dos unless you trust them.

## Live chats

Ask Swoop to chat with someone for you, such as a store’s support chat. It opens the chat, writes, waits for the answer, replies and carries on. It has no time or step limit and ends when you say or type “stop”, or when the chat’s window closes.

- **Sending.** Asking for the chat covers the messages in that one chat, so they go out without “send it”. The first message counts down three seconds. In apps for writing to people you know, such as Messages, Slack or Instagram, you have to ask clearly, for example “keep replying for me until I say stop”. Everything outside the chat follows the usual rules for sending. With auto-approval off, each message waits for you.
- **Your part.** Type or say an update at any time. When Swoop needs a fact it doesn’t have, it plays a sound, asks you in the pill and tells the other side to wait. It never makes up a number: any number of four or more digits has to come from you, your memory notes or the chat. A year is the exception.
- **Left to you.** Passwords and codes, always. ID, card and account numbers go out only if you gave them. Payments, transfers, trades, agreeing to terms and changes to an account need your own words for exactly that, otherwise Swoop asks.
- **Honesty.** Asked whether it is a person or you, Swoop says it is an assistant writing for you.
- **While it waits.** Swoop reads the chat on this Mac and calls Claude only when something new appears or you say something. New messages then go to Claude, with codes and account numbers from the other side hidden. You can use other apps. When Swoop has a reply, it waits for a pause, goes to the chat, sends it and brings you back. The chat’s tab has to stay selected in its window.
- **Limits.** The Mac stays awake during a chat. Closing the lid, locking the screen or quitting Swoop ends it. If Claude can’t be reached, Swoop waits and carries on when it can.

## Memory

Swoop’s memory is a folder of Markdown notes. The first launch creates it from the starter notes in `Resources/Memory`. If a folder named “Swoop Memory” sits next to the note of what Swoop has learned, Swoop uses that one. To pick another, right-click the plane and choose **More → Choose memory folder…**. A changed note is read again before the next request.

| Note | What it holds |
| --- | --- |
| About Swoop | What Swoop is and how to use it |
| Projects | Each project’s other names, folder, GitHub page and website |
| Where to Look | Which app or page answers a question |
| How To | Steps for common jobs |
| Words | Names that get misheard, and what they should be |
| Dictation | Phrases that type longer text, and a writing style for each app, for “type …” |
| Apps | One note per app: what it looks like, where things sit and its shortcuts |
| Sites | One note per well-known website, once Swoop has learned it |
| Pictures | Every picture on one page |

Each line starts with a bold name, then the detail, then `also:` and other names for it. Search matches exact words, parts of words, spelling mistakes and similar sounds, and prefers notes about the app in front. Swoop adds positions it sees and facts you tell it. With **Learn from my typing** on, it also adds shortcuts, names and styles you use. It leaves lines you wrote alone and refuses text that looks like a password, code or long number.

### What apps look like

Swoop keeps a picture of each app it works in, with a number on every button it recognizes and a list of where they are. The picture is for you, to see what Swoop knows. The list is what it clicks by:

- When an app doesn’t name a button, Swoop takes the name from the list, so “click New message” works without Claude having to look for it.
- When Claude looks at a picture of a window, it also gets the places Swoop knows.
- When Claude finds a nameless button by looking and the request works, its place is added to the list.

The whole picture is turned gray and shrunk until one dot covers about four lines of text, so words, names, faces and photos can’t be read back. Blank bars and boxes show where text and images sit, to keep the layout recognizable. Only small buttons whose names are made of ordinary words from a fixed list, such as Search or Back, are put back in sharp. Text boxes get an outline and nothing else. Swoop takes a picture by itself after a request in an app that has none, or whose picture is over 30 days old, and saves it only in the memory folder. For websites it only does this on well-known ones. Password apps are never pictured. Turn it off with **Controls → Remember what my apps look like**. If you rename or move a line and delete its “seen” part, Swoop keeps your version.

A list can be out of date after an app changes. Swoop checks the button that is really there first, and a different name wins over the list. Some apps, such as Chrome and Claude, can only be pictured while their window is showing.

### Models

| Who thinks | When |
| --- | --- |
| Claude Haiku 5.5 | Small jobs, such as telling what kind of message you typed while Swoop works |
| Claude Sonnet 5.6 | Everyday requests, such as opening, pressing, finding and filling in, while **Use my Claude plan** is on |
| Claude Opus 5.6 | Writing a prompt or any other text, questions, buying, booking and paying, live chats with support, requests of more than 60 words, and any request Sonnet gets stuck on. The next request is judged anew |
| GPT-6 Luna and GPT-6.2 Sol | Luna does the small and everyday ones and Sol the hard ones, while **Use my ChatGPT plan** is on. They take over when Claude is off, used up or out of reach |
| Gemma 4 26B on this Mac | With both plans off, or without the internet. It also writes the notes about shared reels and TikToks when there is room. It needs about 17 GB of memory while it works. It thinks for a moment at the start of a request and after something went wrong, about 5 seconds, and takes about 2 seconds for each step in between. The first request after a long break takes about 25 seconds, while it loads. When other apps need the memory, Swoop reads parts of it from the disk as they come up, which takes about 9 GB and is several times slower |
| Qwen3.5 9B on this Mac | Small jobs, and when even that is too much |

Rules pick the model, so choosing takes no time. Swoop keeps Sonnet and Opus ready while the box is up, so neither has to start first. Opus takes more of your plan than Haiku did. For a prompt, Swoop leaves out the picture of the window, which is most of what one takes.

When one can’t be reached in the middle of a request, the next one goes on from there and is told what was done.

**While Swoop works, just type.** A small model tells what kind of message it is, and no step runs until it knows, which takes about a second. A question is answered and the task goes on. “Never mind” stops it. “After that, …” goes in line. “No, do this instead” stops it and does the new thing. Anything else changes the running task.

**The conversation goes on** until an hour passes without a word, also when the box was closed in between. “Start over” ends it. It is kept in memory only.

## What goes to Claude

- **When.** Only for requests the quick path can’t handle, while **Use my Claude plan** or **Use my ChatGPT plan** is on under **Controls**. They need the `claude` or `codex` command-line tool, signed in by you. Swoop never reads or stores the sign-in. Requests count toward your plan’s limits. With both off, the model on this Mac gets the same information and nothing leaves it.
- **What.** Your words, up to a few earlier requests, the memory lines and lessons that fit, the site and path of the front page, a list of the labels and visible text in the front window, and the text in the box you are writing in, up to 3,000 characters. Text in a Terminal and in the address bar is left out of that. On a web page, that includes text further down the page. A picture of the front window goes along at each step, except for Terminal, while **Show Claude the window at every step** and **Look at my screen when needed** are on under **Controls**. With the first one off, a picture is added only when Claude asks for one or the window has almost no labels. Pictures you paste go too. When a request is about something outside the front window, Claude can ask for a picture of every display and the titles of the open windows, without password apps unless **Access** allows them. While Swoop watches a window for you, its text and picture go to Claude when they change. Treat whatever is in the front window as shared when you make a harder request.
- **What not.** Audio, password apps, and windows where a password box has the cursor. The switches under **Access** change the last two. A password you tell Swoop to type into a password box is typed on this Mac and not repeated to Claude, unless **Read passwords on screen** is on or a harder request contains it. A picture of a Terminal window goes to Claude when a request needs its output, so keep keys and tokens off that screen.
- **Limits on Claude.** The tool runs with all its abilities off, so it can only send words back. Text on a page is treated as information, not instructions. Swoop applies its own rules to every step: only sites you name, well-known ones, links on the page or ones in your memory; never a password or code; and nothing that is hard to take back, such as sending, deleting, buying or installing, unless your own words asked for it, before or after. **Access** can lift those last two. Messages in a live chat you asked for are the exception. See **What counts as your yes**.
- **Turning it off** keeps every request on this Mac, apart from pages you open and searches.

## Saved passwords

Open Swoop, go to **Settings** and click **Add…** under **Saved passwords**. Give the password a name, pick the website or app it belongs to and enter it in the hidden field. **Replace…** and **Delete…** are next to each one.

Then open the sign-in page and say “Type my password”. With more than one for the same site, say its name. **Type in password boxes** has to be on under **Access**. If it isn’t, **Turn On…** is in the same place.

- **Where it is kept.** In this Mac’s login keychain and nowhere else. Swoop can’t show it to you again. macOS asks you before another app may read it.
- **Which sites.** Only the exact address you entered, over https. “www.” doesn’t matter, but `gist.github.com` isn’t `github.com`. The browser says what the address is, never the page. Swoop also checks that it is a real browser, and that the box isn’t on someone else’s page inside or around the site.
- **Which apps.** Only the app you picked, going by its signature. A sign-in page of a website inside an app doesn’t count.
- **After an update.** If a browser or app was updated while it was open, macOS can’t vouch for the copy that is still running. Swoop then asks you to quit it and open it again.
- **Which boxes.** Only boxes that macOS itself hides, never its own password windows. Swoop checks all of this again while it types, and stops when something changed.
- **Who sees it.** Nobody. Claude, ChatGPT and the model on this Mac only learn that a password is saved for a box. It isn’t in the history, the logs, the memory or a chat. After you press “Show password”, Swoop takes no pictures of that window and doesn’t read that box.
- **What it can’t stop.** The site or app itself gets the password, as when you type it. So does anything on the Mac that you let watch the keyboard or the screen.

## Controls and privacy

- **Access** sets how much Swoop may do. **Careful** asks before each step. **Standard** asks before steps that are hard to undo, unless you asked for them. **Full access** turns everything on. Or mix your own from six switches, each of which says what it exposes before it turns on:

  | Switch | What it allows |
  | --- | --- |
  | Type in password boxes | Fill in passwords and codes you give it and the ones you saved, in real password boxes only |
  | Work in password apps | Open and use password managers and Keychain Access. For harder requests, what they show goes to Claude |
  | Read passwords on screen | Reveal, read and copy them. For harder requests they go to Claude |
  | Act without asking or counting down | Send, delete, buy and pay at once |
  | Open any file or program | Hidden files, scripts and installers too |
  | Answer macOS’s own pop-ups | When you ask, press **Allow** for an app or fill in the administrator password |

  All six start off. With all six on, Swoop also runs shell commands by itself, and has its own code changed when you ask for that: it opens Claude Code in its source folder in a terminal tab, with your own settings for what Claude Code may do. Whatever you choose, Swoop doesn’t save passwords in its notes, tell them to someone in a live chat unless you gave it that one to pass on, learn from password apps or take orders from text on a page, and your own “not yet” still makes it wait. None of them unlocks the Mac. Only you can, from your phone.

  **macOS’s own pop-ups** follow a stricter rule than the rest, unless you have Full access. Then Swoop answers the ones that belong to your request. Without it, Swoop lets something through only when your words ask for it: “press Allow”, “approve it” or “my password is …”. One yes is for one pop-up, unless you say all of them. If a pop-up comes up in the middle of something else, Swoop shows you what macOS asks and waits for your yes. Words you gave earlier for a timer or a watched window don’t count, since you may not be there. Apps you picked on the **Now** page are the one exception. See **Saying yes for you**. **Don’t Allow** and **Cancel** need no yes. An app that only pretends to be one of these macOS windows is left alone.

  **Full access is the one thing that decides.** With all six on, nothing is asked, reviewed or counted down, and Swoop doesn’t hand a step back because of what it is. A message or a prompt goes as soon as it is written. Swoop doesn’t ask you questions either: it takes the likeliest answer, says at the end what it assumed, and carries on through a long request, leaving out only a part that doesn’t work. Only your own “don’t send it yet”, “draft …” or “let me see it first” holds a step. “Don’t ask me” and “stop holding it back” mean go ahead, and “keep my Mac awake” works anywhere in a longer request. Two things aren’t Swoop’s to answer: a question that Claude or ChatGPT asks you about their own steps, and the switch for Full access itself. The note “Claude Full Access Controls” has the same six switches, see **Saying yes for you**. The code is in `Sources/Policy/FullAccess` and `Sources/Swoop/FullAccess`. The older rules that ask are in the two `AskFirst` folders, and only Careful, Standard and your own mix use them. If a button or a page doesn’t work the first way, it tries another way, and if none works it says which ones it tried.
- **Auto-approve supported actions** is what Standard and Full access turn on. It is only about Swoop’s own steps. Questions from ChatGPT and macOS are under **Saying yes for you**, and “turn off auto-approve” ends both. Right-click the paper plane and use **Controls** to change this when idle. It skips the review step for ordinary actions, including model-selected actions, launches, edits, links and searches. Steps that are hard to take back have their own rule, **What counts as your yes** below. A mistaken interpretation can modify content or expose a query to an external website. New preference profiles start with auto-approval off.
- **Quick actions** applies when auto-approval is off. It allows explicit scrolling, window moves, restoring the last move, certain built-in app launches and a small set of native navigation buttons to run directly. Turn off both settings to require review for every action. A proposal expires after 45 seconds. Check the entire preview, including the web destination, field or app path.
- **Wait while I use the mouse** starts enabled. If you move the mouse or type during a longer task, Swoop pauses and looks again before it continues.
- **Overheard speech.** When Claude judges that words clearly weren’t meant for Swoop, nothing happens. Those words were still sent to Claude to decide that, so turn the mic off for private conversations.
- **Keep the mic on until I turn it off** starts enabled and is about the mic button. Each pause ends a request, not the session. The mic keeps going while Swoop acts, answers and types, and when another app has the keyboard. It turns off when you press the mic, press Escape, say “stop listening”, hide the pill, or the Mac sleeps. The pill shows what it hears. Speech that isn’t a request is ignored. After a quiet moment that goes for short things too, such as “send it” or “delete the note”, because they could be meant for someone else. Say “Swoop, …” first then. Even so, a TV or another person can be misheard as a command, so turn on **Only listen to my voice**, or turn the mic off when you’re done. In silence the speech model rests. Uncheck the setting to stop after one request.
- **Stream voice commands** starts enabled. Swoop can open an app, move a window or scroll before you finish the sentence, once the next step has begun. This requires Quick actions or auto-approval. If the first clause changes, Swoop stops the rest. Words you dictate are never typed early. Swoop waits until you pause, puts them in order and then types.
- **Open apps with Spotlight** starts enabled. An app that is already open comes forward directly, which is faster. For the others it uses your Spotlight shortcut, or the system’s `spotlight:` link if that shortcut is off.
- **Find answers online** starts enabled. When something is private to you or changes daily, Swoop looks it up in your browser with your sign-ins instead of refusing. It opens a page it knows, a page you taught it, or a well-known site the model suggests. Otherwise it searches Google, which sends the question to Google. Questions about your own accounts (“my”, “do I have”) are never searched unless you ask for a search. Swoop reads the page with Claude, or with the local model when Claude is off. If the answer isn’t there, it can scroll and follow up to four links or page tabs on that site. It never presses buttons or types while looking. If the page asks you to sign in, you do that. Uncheck the setting to keep every question on this Mac.
- **Keep models warm for 10 minutes** starts enabled. Opening the pill begins loading Parakeet, and the answer model when no plan is on. Kokoro can also warm up when idle. Hiding clears prompts, images, action history and proposals. Your last 40 typed or spoken requests stay in memory for ↑ and **Recent requests** until you choose **Forget them** or quit. Requests that look like they hold a password or code are left out. The text of the last request stays in memory for ten minutes so you can still correct it. Idle workers may stay in memory for up to ten minutes after use. Uncheck the setting or choose **Release model memory** to free them. Sleep and memory pressure also release idle models.
- **Look at my screen when needed** starts enabled and needs Screen Recording. Swoop takes one picture of the front window when you ask about the screen, when labels alone don’t identify a control, or for each step in Steps mode. The status says “Looking at” and the app’s name. These pictures go to the local model, and to Claude for harder requests, and are never saved. The ones in Swoop’s memory are separate and blurred. See **What apps look like**. Password apps and windows with a focused password box are not captured unless **Access** allows it. When the local model finds a control only by looking at the picture, it is highlighted and waits for your approval, even with auto-approval on. In a longer task, Claude can click a spot in the picture if the app has no labels.
- **Learning** keeps five lists in a Markdown note: shortcuts, which replace a phrase with a command; learned by doing, which holds steps that worked once; lessons, which go with each model request; where to look, which pairs a question with the page that answered it; and still working on, which lists requests that failed and why. A request leaves that last list once it works. Voice and typing work the same way. Swoop saves what you say as feedback, the request it is about, pages that answered a question (without search text) and requests that failed. It refuses text that looks like a password, code or long number. Learned by doing needs no teaching. When Claude finishes a short request with plain steps, such as opening a page and clicking a tab, Swoop saves them and runs them at once the next time, also when you word it a little differently. It skips anything with typing, sending, deleting, an answer, a number, or words like “latest” or “tomorrow”, buttons whose app or site you didn’t name, and buttons that act on whatever is open, such as Archive or Reply. If the steps fail, or you say “no”, “wrong” or “stop”, it forgets them and works it out again. Edit or delete any line in the note. A learned command passes the same checks and approvals as one you type, and it can never type text for you. Open the note from **More → What Swoop has learned…**. It starts in the Swoop support folder. To keep it in an Obsidian vault, quit Swoop, run the command below, then reopen it. A synced vault also syncs this note.

  ```zsh
  defaults write local.swoop.assistant learningNote "/path/to/vault/Swoop Learned.md"
  ```
- **Layouts.** Swoop starts with built-in guesses for where things sit in Claude, ChatGPT and Chrome, then remembers where each labeled control was the last time it worked. It uses that to look in the right place first and always checks the control’s label before pressing. Choose **More → Learn my apps’ layouts** to visit all three and learn them at once. Names and positions are kept in `layouts.json` in the Swoop support folder, never page contents.
- **Share window once** applies to the next request. **Live view** tracks a single chosen window for up to ten minutes. A hollow cyan dot means one-shot sharing is queued. A solid dot means live view. Swoop refreshes the latest frame and OCR after a 1.25 second pause between captures. It uses the local model on demand. It captures no system audio. A different foreground app, different window, protected field, permission loss, sleep or hiding the pill stops live view. Right-click and choose **Stop live view** at any time. A window may contain sensitive material, including browser tabs and private pages. Swoop cannot detect every secret.
- **What Swoop may do.** Everything except passwords, unless you turn those on under **Access**. It works in every app, Terminal and System Settings included, and answers dialogs. Without those switches it never types, shows or copies passwords, passcodes, login codes, recovery keys or API keys, and it stays out of password managers, Keychain Access and macOS’s own pop-ups. When something needs one, it gets the rest ready and tells you.
- **What counts as your yes.** This holds unless **Act without asking or counting down** is on. Some steps are hard to take back: sending, deleting, buying, paying, booking, installing, signing in or out, accepting or allowing, sharing, calling, restarting and running a command. Asking for a prompt, or to tell or ask Claude or ChatGPT something, counts as asking to send it. When your own words ask for that step, Swoop shows it, counts down three seconds and does it. Payments show the price and count down six seconds. If your words don’t ask for it, or say to wait, Swoop shows the step and asks for “do it”, “send it” or “delete it”. It also asks when you add a condition or a later time, such as “buy it if it’s under ten dollars” or “send it tomorrow”, because it shouldn’t judge that alone. “Wait”, “actually no” and “never mind” take back what you asked for. The button has to match what you said: “delete the note” is no yes to “Delete account” or “Delete all”. One request covers one of each, unless you said a number or “all”. Say or type “stop”, or press Escape, during any countdown. Only what you say, type or press in Swoop yourself counts. Text on a page, in an email or in a chat never does.
- **Payments** need a price Swoop can read on the screen. If there is none, or two that differ, it asks. If the price changes during the countdown, it stops.
- **Where it can still go wrong.** Swoop judges a button by its name and the dialog around it, and a name can’t prove what a button does. A misheard request can also count as a yes. The countdown is your chance to stop it, so watch it for anything that matters. With **Answer macOS’s own pop-ups** on, a misheard “allow” could give an app your camera, files or screen.
- **Keys and clicks.** Swoop presses shortcuts such as New, Find or Back freely. Copy, cut, paste, close and quit need a matching word in your request, and so do single letters and Control combinations. Locking, logging out and force quitting count as hard to take back. A click at a spot is allowed only inside the front window, when nothing covers it and it isn’t a password box. In the background Swoop only presses a button whose name matches exactly, one at a time. It doesn’t type or click a spot there, and leaves steps that are hard to undo for when the app is in front, unless questions are turned off.
- **Learn from my typing** is off until you turn it on under **Controls**. Swoop then notices three things: shortcuts you use three times in an app, names you type three times that no dictionary knows, and whether your chat messages start with capitals and end with periods. Each becomes one line in a note, marked “seen” with the date, that you can change or delete. What you type is never saved or sent. Only the word being typed and a few counts are held, in memory, until Swoop quits. Words with numbers or symbols are skipped, and so are Terminal, password boxes, password apps, private browser windows and text that apps type themselves.
- **Model limits** include possible incorrect matches, missed labels and hallucinations. The local planner can choose only numbered actions. A point it finds in a picture can draw a highlight or suggest the control under it for your approval. A model-produced rewrite requires a selection request. Turn off auto-approval to review the replacement first. Read aloud is opt-in and speaks up to 360 characters. The last few requests can inform the next one. Swoop learns from feedback you give it and from steps that worked. The model itself is not retrained.

## Permissions

Right-click the paper plane and choose **Enable Right ⌘ ⇧ S…** (or the shortcut you picked) or **Permissions → Accessibility** to grant Accessibility. Use **Permissions → Microphone** for speech and **Permissions → Screen Recording** for optional window images. Live view requires both Accessibility and Screen Recording. **Permissions → Full Disk Access…** opens System Settings for manual inspection. It does not grant access. The check mark means Swoop can open a file only Full Disk Access allows. This broad permission is optional for the shortcut and can expose sensitive files. Use **Permissions → Recheck** after changing permissions. Opening an app by name and asking a typed question work without these grants.

When macOS requests a relaunch, quit Swoop and reopen `~/Applications/Swoop.app`.

**Keeping permissions across updates.** macOS ties permissions to the app's code signature. Put the hash of a certificate from `security find-identity -v -p codesigning` in `.local/signing-identity`, then package. The first build signed that way needs its permissions granted once. After that, install every update with:

```zsh
Tools/package && Tools/update
```

`Tools/package` stops if macOS would treat the build as a different app. `Tools/update` does nothing while Swoop is in the middle of a request, unless you add `--now`. Then the new version goes on with it, except for a request with a password in it or one from Claude or ChatGPT. Those end. It keeps the old version in Backups, compares permissions before and after, and restores the old version if any are missing. The report covers Accessibility, Microphone, Screen Recording, Input Monitoring, Full Disk Access and the global shortcut. macOS can still ask you to reconfirm Screen Recording from time to time.

Check the current copy of Swoop in System Settings → Privacy & Security. Leave permissions for unrelated apps alone. The setup report reflects the standalone launch or last recheck, not an independent check of live speech or apps.

## Local runtime

- Native AppKit host built using Xcode. Speech uses FluidInference/FluidAudio 0.18.8 from GitHub with the TTS trait, pinned in Package.resolved. Parakeet Ultra, a 0.6B model in Core ML form, does the listening. It takes well under a second to load most times, and up to a few minutes after an update while macOS prepares it. The small Parakeet EOU 120M model with 160 ms chunks covers until then. Kokoro 82M uses the English af_heart voice. CAM++, a model with about 7 million parameters (28 MB), tells voices apart. It runs on the processor, inside the same sandbox, in a few hundredths of a second.
- The Python 3.12 worker uses MLX on Metal, mlx-vlm and two checkpoints: Gemma 4 26B-A4B (QAT, 4-bit, by the LM Studio team) and the mlx-community Qwen3.5-9B-MLX-4bit. The runtime uses an isolated uv environment and its existing local Python interpreter. Keep the uv Python 3.12.12 installation in place. Runtime packages and hashes are pinned in uv.lock.
- Local model files and runtime live under `~/Library/Application Support/Swoop`. The installed app does not depend on this source folder. Model manifests in Manifests contain the revisions and Hub file hashes used for verification. The installer used only the approved Hugging Face projects, GitHub Swift dependency and PyPI dependencies. `Tools/models.py parakeet-ultra` fetches or checks the larger speech model, `Tools/models.py cohere-nano` the one that reads each sentence a second time, and `Tools/models.py campplus` the one that tells voices apart.
- With a plan on, requests use the Claude command-line tool (Claude Haiku 5.5 for small jobs, Claude Sonnet 5.6 for everyday ones, and Claude Opus 5.6 for writing, questions and hard ones) or the Codex app server (GPT-6 Luna, and GPT-6.2 Sol for hard ones). Both run outside the worker sandbox, because they need the network and your sign-in, with their tools, connectors and saved sessions turned off.
- Workers use inherited pipes, offline Hugging Face settings and a macOS sandbox profile denying network access. The profile limits user-home reads and writes, allowing runtime files, scratch space and specific model caches. The Swift host owns user permissions. Its policy restricts actions independently of model responses. The profile is a defense in depth measure and relies on the macOS sandbox-exec tool. It does not sandbox the entire host or guarantee protection against a compromised OS.
- Swoop does not intentionally save window images or action history to disk. What you dictate and ask, and what Swoop answered, is kept in `journal.json` unless you turn that off. See **Swoop’s window**. The other exceptions are files in the support folder that only you can read: timers in `later.json` until they are done, watched windows in `watching.json`, what Swoop keeps doing in `standing.json`, the request that is running in `unfinished.json` until it is over, and the list of what you shared in `shared.json`. The memory and learning notes hold what you taught it. Anthropic’s terms for your plan cover what is sent to Claude. The system may keep runtime caches. The setup report setup-check.json contains permission, shortcut, auto-approval, Access and startup visibility flags. The report refreshes after an upgrade and when checking permission or shortcut availability. Test logs in .local contain generated fixtures.

## Verification and maintenance

Right-click **More → Check local models** to run generated speech through the command parser, time direct routing, test synthetic controls and planning, read a generated image, and ask Claude four made-up requests, which use a little of your plan. This check uses no physical microphone, playback, live screen or app control.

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

`Tools/lab/run` tests longer tasks. It builds a test copy of Swoop with its own settings, opens stand-in Claude and Chrome apps with made-up pages, runs a list of requests from a JSON file and removes the test copy. Nothing in it reaches the released app.

`Tools/lab/standing NEW-FOLDER` checks what Swoop says yes to and what it leaves alone, with stand-ins for ChatGPT, Claude and macOS. Nothing real is answered. `Swoop --check-shared FOLDER LINK…` reads links and files into notes in a folder of its own, and says how long each part took. `Swoop --check-notes FOLDER` writes notes with the same title, moves and renames them, and looks whether each post still finds its own. `Swoop --check-sign-in FOLDER` opens the sign-in window for Instagram and TikTok, types nothing and leaves pictures of it. A made-up cookie that is never sent plays the person who signs in.

`Tools/lab/phone` opens a test copy that the iOS Simulator can pair with, with its own pairing and full access off. A debug build of the phone app in the Simulator plays recordings from the folder in `SWOOP_TEST_SOUNDS` instead of using a microphone. With `--dry` it only writes down what a finger would do. With `--locked` a stand-in lock screen is up, and with `--alone` it looks after a made-up Mac whose lid and battery are set with files. The test copy never locks this Mac, puts it to sleep or changes its settings. With `--ask` other apps can give the copy tasks, through `AskSwoop --at "$HOME/Library/Application Support/Swoop/lab/ask.sock"`. `Tools/lab/Practice.swift` is a window to try fingers on, which writes down what reaches it. `Tools/lab/phone stop` removes the copy. With `--debug` it is built faster and runs slower.

`Tools/lab/moon` checks everything Noctal does in such a copy: it presses each switch, menu and button behind the moon, in its windows and on the Keep Awake page, and reads what changed. `Tools/lab/pocket-moon` does the same over the connection the phone uses. Neither needs the mouse, and this Mac’s own settings, apps, sound and sleep stay as they are. `Tools/lab/lid closed` and `open` tell Noctal that the lid moved, without touching it.

`--check-browser` does the same in your own Chrome: Gmail, its Starred list, a question about the page, and your Claude usage. It saves only pass or fail for private pages, in `browser-check.json`. `--check-spotlight` opens TextEdit through Spotlight and records how long it took.

To remove Swoop, quit it, run `Tools/awake --remove`, revoke its permissions and move the app and its Swoop Application Support folder to Trash. That support folder also contains models and backups. Keep the project to retain the source.

## Credits

Swoop is modeled on the behavior OpenAI describes for Skydive. No Skydive code was used or decompiled. These open-source projects were read for ideas, and no code was copied: [benson](https://github.com/kenveroworks/benson), [freefall](https://github.com/walidboulanouar/freefall), [wingsuit](https://github.com/loperdev/wingsuit), [open-skydive by Nexting-ai](https://github.com/Nexting-ai/open-skydive), [localdive](https://github.com/EschatiaLabs/localdive) and [open-skydive by Rikinshah787](https://github.com/Rikinshah787/open-skydive). The idea of pressing buttons in the background came from the descriptions of [DeskDive](https://github.com/lymvista/DeskDive) and [OpenSkydive by Mars-CRM-Agent](https://github.com/Mars-CRM-Agent/OpenSkydive).

Keeping the Mac awake, the usage page and the chats window come from Noctal, which is based on [Insomnia by Krish Garg](https://github.com/kgarg2468/Insomnia), under the MIT license in `Resources/Noctal/LICENSE`.

Speech recognition uses [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) by moondream, based on NVIDIA’s parakeet-tdt-0.6b-v3, in the [Core ML version by FluidInference](https://huggingface.co/FluidInference/parakeet-ultra-coreml), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Each finished sentence is read a second time, more accurately, by Cohere Transcribe 2.0 Nano, in the [Core ML version by FluidInference](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml), licensed under Apache 2.0. Without that model, or when it isn’t done in time, the first reading counts. Voices are told apart with [CAM++](https://www.modelscope.cn/models/iic/speech_campplus_sv_zh-cn_16k-common) from FunASR and 3D-Speaker, in the [Core ML version by FluidInference](https://huggingface.co/FluidInference/campplus-coreml), under its own license. The model files are not part of this repository.

## License

Swoop is under the [MIT license](LICENSE). The parts from Noctal and Insomnia keep the license in `Resources/Noctal/LICENSE`, and the speech models keep their own.
