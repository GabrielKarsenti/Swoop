# Swoop 3.7

Swoop does two jobs in one free app. It is an assistant that works your Mac by voice, like Skydive, and a dictation tool that types what you say into any app, like Wispr Flow. It lives in `~/Applications/Swoop.app` and starts hidden behind the paper plane in the menu bar. Open Swoop again from the Dock, Finder or Spotlight, or say “open Swoop”, to see its window with your history, stats, words and settings. There is no login item, wake word or automatic screen sharing. **Fn types what you say. Fn + Control does what you say.** The mic is off until you turn it on, and then stays on until you turn it off. There is one box for everything: the wave while you dictate, typing to Swoop, and its answers. It starts at the bottom of the screen. Drag it anywhere and it stays there, also after a restart. It is 240 × 36 points and grows as needed, away from the nearest edge, so nothing you type or it says is cut off.

Most commands run entirely on this Mac. Harder requests go to Claude through the Claude command-line tool, signed in with your own plan. See **What goes to Claude** below, including how to turn it off.

**You decide how much it may do.** Under **Access** in the menu, pick Careful, Standard or Full access, or set each switch yourself. See **Access**.

## Get Swoop

You need a Mac with Apple silicon, macOS 14 or later, about 12 GB of free space and [uv](https://docs.astral.sh/uv/). The `claude` command-line tool is optional and handles the harder requests.

1. Download the newest `Swoop` zip from Releases and open it.
2. Open **Set Up Swoop.command**. Apple hasn’t checked Swoop, so macOS blocks it the first time. Go to System Settings → Privacy & Security, scroll to Security and click **Open Anyway**. It says what it will download, about 8 GB, and asks first.
3. Open Swoop from the Applications folder inside your home folder, and allow it the same way.
4. Click the paper plane and allow Accessibility and the microphone. For the first minute or so it hears you with a smaller speech model, while macOS prepares the large one.

To build it yourself, clone the project, then run `Tools/setup` and `Tools/package --build --install`. `Tools/share` makes the zip. An app signed without a certificate has to be allowed again after each update.

## How it works

1. **Ears.** Two local speech models listen. The larger one rereads the current sentence up to ten times a second, so words appear as you say them and get corrected at the end of the sentence.
2. **Quick path.** Commands Swoop already understands, such as opening an app, a project or a bookmark, run at once from rules and memory.
3. **Memory.** Plain notes say what Swoop is, where your projects are, where to look for answers and where things sit in each app. You can edit them in Obsidian or any editor.
4. **Claude.** For anything looser, Swoop sends the request, the memory that fits it and a list of what the front window shows. Claude replies with steps. Swoop checks each one against its own rules, does it, looks again and repeats, up to 60 rounds. It stops sooner when nothing works. Steps that worked once can run without Claude the next time.
5. **Offline.** Without Claude, the local Qwen model and the rules carry on with simpler requests.

## Start here

| Control | What it does |
| --- | --- |
| Hold Fn (🌐) | Dictate into any app. Let go and the cleaned-up text appears at the cursor. See **Dictation with Fn**. |
| Fn twice, or Fn + Space | The same, hands-free. Press Fn to finish, or Escape to throw it away. |
| Fn three times, quickly | Never mind. Nothing is typed. |
| Hold Fn + Control | Say what to do, from any app. With text selected, say how to change it. Otherwise it is a normal request. |
| Fn twice, then Control twice | Talk to Swoop hands-free. The mic stays on for as many requests as you like. |
| Fn twice, then Control once | Type to Swoop. |
| Control twice, while typing to Swoop | Switch to talking. |
| Escape, while talking to Swoop | Switch to typing. The mic turns off. |
| Fn, while Swoop is open | Leave Swoop. Keep holding it to dictate right away. |
| Right Command + Shift + S | Type to Swoop, or refocus it. Global use needs Accessibility. **Type to Swoop with** in the menu offers Control + Space or Option + Space instead. |
| Command + V in the pill | Paste up to four pictures and ask about them. See **Pictures you paste**. |
| ↑ in an empty pill | Bring back an earlier request, to run it again or change it. ↓ goes forward. |
| Escape while typing, either Command + Shift + X, or the upper-left × | Stop, clear and hide. |
| Space + S in the empty focused pill, or the mic button | Turn the mic on. It stays on through as many requests as you like. Use again to turn it off, or say “stop listening”. |
| Control + Command + V | Type the last dictation again |
| Say “stop” | Stop the current action. The mic stays on. |
| Space + E in the empty focused pill | Stop, clear and hide |
| Return | Submit typed input |
| Type while Swoop is working | The pill always takes typing. Return adds to the request or changes it, “stop” ends it, and an answer goes to whatever Swoop asked. Steps wait while you type. |
| Read an answer | Answers drop down in a box below the pill, up to 320 points tall. It is as narrow as its lines allow and up to 560 points wide, so short lines stay whole. Scroll for more, or select text and press Command + C. Short action results stay in the pill. Longer results and errors use the box too. |
| × at the top left of an answer | Close it. |
| Drag the box, the wave or an answer | Move Swoop anywhere, on any screen. It follows the mouse and stays where you let go. **Put It Back** under **Settings** undoes it. |
| Keep typing | When a typed request is done, the pill is ready for the next one, with the answer still showing. If you clicked or typed somewhere else meanwhile, Swoop leaves the keyboard there. The next request replaces the answer. |
| Hide the pill | Remove the answer. Nothing is saved. |
| Click the paper plane | Open or hide without the global shortcut |
| Right-click the plane or pill | Modes, Controls, sharing, permissions, Copy response, Read aloud and diagnostics |
| Click the three dots when a review is pending | Review one proposed action, inspect its target and choose Approve step or Cancel |

Either Shift key works. Left Command + Shift + S stays with the current app. If both Command keys are down, or if Swoop cannot identify the side, it leaves the shortcut alone. While hidden, Swoop ignores Escape and Command + Shift + X. Space alone is never a global shortcut. In the pill, Space combinations are disabled when the editor has a draft. Secure input, keyboard remapping and third-party shortcut tools can affect global shortcuts.

## Things to try

Start in **Auto**. These are command examples. App support depends on the current window, its accessibility labels and permissions.

| Try saying or typing | What happens |
| --- | --- |
| “Open Claude and write a prompt that says make the button blue” | Open Claude first, find the prompt box, then type your words each time you pause. Say “scratch that”, “clean that up” or “stop typing”. |
| “Write a prompt in my current Claude” | Find the open Claude window and its prompt box from memory, then type what you say next. |
| “Reply to Maya that I’ll be there and send it” | Write it, show it, count down three seconds and send. Saying “send it” in the request is the approval. “Text Maya that …” counts too. Say or type “stop” to cancel. |
| “Write a prompt that says make the button blue and send it” | The ending is for Swoop, not part of the text. It types “make the button blue”, counts down and sends. “… but don’t send it yet” is cut off the same way, and then it waits. |
| “Draft a reply to Maya” | Write it and leave it. Nothing is sent until you say or type “send it”. |
| “Reply to Maya” | You said neither, so Swoop shows the text and asks. |
| “Send it” | Send what is written in the front window, after the same countdown. |
| “Delete the note about soup”, “Buy the blue notebook”, “Install the update” | You asked for it, so Swoop shows what it is about to do, counts down and does it. A payment shows the price and counts down six seconds. |
| “Do it”, “delete it” | Go ahead with something you didn’t ask for by name. Swoop shows it first. |
| “In Terminal, run git status” | Type the command, show it, count down and run it. |
| “Write a prompt about a budget app” | Swoop writes it and puts it in the prompt box. |
| “Read the email from Maya and draft a reply” | Work through several steps: open it, read it, press Reply and type. The draft waits for “send it”. |
| “Learn this screen” or “show me what Messages looks like” | Keep a blurred picture of the front window with its buttons numbered, or open it. |
| “Actually, make it shorter” | Change course while Swoop is working, by voice or by typing. |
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
| “How much usage do I have left in Claude?” | Work out which page has the answer, open it in the browser, read it and tell you. Battery, storage, time and macOS version are answered on the spot. |
| “When I ask that, go to example.org” | Teach Swoop where an answer lives. It also remembers pages that worked. |
| “Learn that” | After a request fails and you find wording that works, link the two. If both name the same thing, Swoop does this by itself. |
| “Press Command N” | Press a shortcut. |
| “Open Finder then move it left” | Swoop resolves the app, checks the front window and verifies its new position. |
| “Put Finder and Notes side by side” | Arrange both apps in four steps. Each needs a regular movable window. |
| “Restore window” | Return the last moved window to its earlier frame if it still matches. |
| “Scroll down then move the window to the right” | The first scroll can start while speech is still in progress. |
| “Open Chrome and open my Gmail inbox” | Open common web apps by name: Gmail, Google Calendar, Drive, Docs, Sheets, Slides, Maps and Photos, Outlook, YouTube, GitHub, LinkedIn, Reddit, Wikipedia, Netflix, Amazon and about 30 more. An installed app with that name wins. Swoop keeps using the browser already in front, or the one you name. |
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
| “Next time use Safari”, “Remember that I use Blender for 3D” | Save a lesson for later requests. With Claude on, a correction is also acted on right away. |
| “What have you learned?”, “Forget that” | Show what is saved, or remove the last thing saved. |
| “Press Pause in Spotify in the background” | Press one button in an app that stays behind the others. The pointer, the keyboard and the front window don’t move. Swoop says what it saw change. |
| “Type … in the password box and press sign in” | Fill in a password box, once **Type in password boxes** is on under **Access**. It shows only dots and never uses an ordinary text box. |
| “Ask how does a heat pump work?” | Send a question to the local Qwen model. Use Ask to keep every request conversational. |

**Modes** are available from the right-click menu. Auto handles commands and questions. Ask answers locally. Guide only highlights. Assist tries to match unmatched requests to labeled controls. Steps can ask Qwen to select a next action from the available list. A sequence supports up to 12 actions. The planner rechecks the window after each step and stops on repeated suggestions. Model-selected steps follow the same auto-approval setting as other supported actions. A press or scroll reports delivery, which does not establish the intended result. A press in the background also looks at the window again and says whether anything changed. Stop prevents future steps and cannot undo work already performed.

## Dictation with Fn

Hold Fn, talk and let go. Or press Fn twice, or Fn + Space, talk as long as you like and press Fn once more. A third quick press throws it away. Swoop listens to all of it first, puts it in order, and only then types it at the cursor in whatever app you are using. It is free, has no word limit and runs entirely on this Mac.

- **What you see.** Only a small wave, where you keep Swoop’s box, which moves with your voice. White means Swoop types, blue means it does what you say. Click it to finish. The words stay off the screen until they are at the cursor. To watch them as you talk, turn on **Show my words while I dictate** under **Controls**. The countdown before Return always shows.
- **Cleanup.** Um, uh, yeah, “you know” and a filler “like” go, and so do repeated words and false starts. “Tuesday, no wait, Wednesday” becomes “Wednesday”. If you change the order while talking, the text comes out in the order you settled on. Say “comma” or “new paragraph” for layout. Days, numbers, names and layout go by rules. The rest goes to Apple’s on-device model, which needs macOS 26 with Apple Intelligence on. Without it you get the rules alone.
- **New lines.** “New line”, “new line, new line”, “press shift enter”, “do like two shift enters” and “skip a line” are always instructions. They become line breaks and are never typed as words. “A new line of shoes” stays as you said it.
- **Your words stay yours.** Swoop checks the model’s text against what you said. If it answers you, drops a point, changes who does what, loses a “not” or shuffles things, Swoop asks once more, then tries single sentences, and otherwise keeps your own words. After five seconds it stops waiting and uses the rules. It can still get something wrong, so read important text before you send it.
- **Change text by voice.** Select text and hold Fn + Control: “make it shorter”, “more polite”, “turn this into a list”, “translate this into Spanish”. The result replaces the selection, and Command + Z brings the old text back. Plain Fn does this too when what you say is clearly an instruction, such as “make this shorter”. Check translations, since the on-device model can pick a wrong word.
- **Lists.** “One, slides. Two, the demo. Three, the adapter” comes out as a numbered list. “Bullet point …” makes bullets.
- **Phrases and styles.** The Dictation note holds text you use often, so “insert my sign off” can type your whole sign-off. It also sets a style for each app: formal, casual without the last period, or very casual without capitals.
- **Other languages.** The speech model also writes other European languages. Those are typed as heard, without the cleanup.
- **Words to remember.** Say “my last name is spelled K-O-R-S-E-N-D-I”, “remember the word Noctal” or “when I say slew, I mean Swoop”, or add them on the **Words** page of Swoop’s window. Swoop listens for those words and spells them your way, also when they come out a little differently.
- **Names.** Swoop spells names the way they appear in the window you are typing in. If you correct a name after a dictation, it adds your spelling to the Words note. Names in the Words note are spelled your way. A misheard form that is also a real word, such as “claw”, is only corrected where a name has to be, as in “ask claw”. Names that fall apart when they are heard are put back together: “open open claw” is “open OpenClaw”, and “the read me” is “the README”. The names of your apps are listened for too.
- **Where it types.** At the cursor, also in Terminal, where new lines are left out so nothing runs. Never in password tools or password fields. With no text box in front, the text is copied and shown in a box so you can paste it. It sends nothing unless you end with “press enter”. Then it counts down three seconds and presses Return, and Escape stops it.
- **Other apps that use Fn.** While Wispr Flow is running, Swoop leaves Fn alone. Quit it and Swoop takes over. If the emoji window opens when you press Fn, choose **Do Nothing** for “Press 🌐 key to” in System Settings → Keyboard.
- **Background noise.** Swoop listens for a voice close to the microphone and hears the rest of the room as silence: fans, keys, music, a TV, people further away. It learns how loud you usually are at each microphone, and only that number is kept. Whispering usually works too. This part goes by loudness, so somebody as loud as you still gets through unless you turn on the next one.
- **Only your voice.** Turn on **Only listen to my voice** in Swoop’s window under **Settings → Voice**, or ask Swoop to “only listen to my voice”. “Listen to everyone” turns it off. Swoop learns how you sound from your next dictations, about 12 seconds of talking, and from then on leaves out sentences by anyone else, however loud they are. It learns each microphone separately and is more forgiving on a new one. A whisper isn’t compared, a very short word goes with the sentence before it, and when two people talk over each other in one sentence, the whole sentence is kept or left out. If it leaves out something you dictated and may have been wrong, it says “That didn’t sound like you”, or “Part of that didn’t”. Press ⌃⌘V, and Swoop types the missing words and learns from them. Calls from your phone aren’t compared. What it keeps is a list of numbers in one file on this Mac that only you can read. The words can’t be read back from it, and **Forget…** in the same place deletes it. This is for comfort, not a lock: a recording of you, or someone who sounds a lot like you, can get through.
- **Microphone.** With Bluetooth headphones, Swoop listens through the Mac’s own mic, which is clearer and keeps your music from dropping in quality.
- **Privacy.** Dictation never leaves the Mac. What you dictated is kept in a history on this Mac, so you can find it again. See **Swoop’s window**.

**Dictate with Fn**, **Show my words while I dictate**, **Clean up what I dictate**, **Spell names like the screen and learn my fixes**, **Keep my history** and **Edit my phrases and styles…** are in Swoop’s window under **Settings**, and in the menu under **Controls**.

- **Sending by voice.** End with “press enter”, “send it”, “send this prompt” or “now send the prompt”, and Swoop sends what you wrote. Those words are never typed. Saying it twice is fine.
- **Changing your mind.** “If you bake, if you cook right there” becomes “if you cook right there”. Swoop keeps the version you ended on.

## Swoop’s window

Open it from the menu, by opening Swoop a second time, or by saying “open Swoop”, “open your settings”, “show me my dictation history” or “show me my stats”. The Dock icon is there while the window is open.

- **Home** shows the words you dictated in the last seven days, your words a minute, your days in a row, the time saved, a chart of the last 14 days, the apps you dictate in and your latest dictations. Time saved compares your talking with typing at 40 words a minute.
- **History** keeps the last 2,000 dictations and requests, with what Swoop answered or did under each request, step by step. Search it, copy or delete one, or delete everything. The numbers stay. Requests from before version 3.6 have no answer, since it wasn’t saved then.
- **Words** lists the names Swoop spells your way. Add or remove them here.
- **Shortcuts** lists every key and spoken instruction.
- **Settings** has every switch from the menu with a short explanation, how much Swoop does without asking, and **Put It Back** for the box.

The history is one file, `journal.json` in the Swoop support folder, that only your user account can read. It is not in the memory folder, isn’t synced and is never sent to Claude. Text that looks like a password, code or long number is counted but not kept, and so is anything said while a password box is in front. The same goes for answers, and a request that wasn’t kept has no answer either. Turn off **Keep my history** to keep only the numbers.

## Notices and Swoop’s own settings

A plain report such as “Opened Messages” goes away after five seconds, unless the mouse is on it. Lists, answers, questions and problems stay until you close them with the × at their top left, ask something else or hide Swoop.

Swoop can open its own window and change its own switches: “open yourself”, “turn off quick actions”, “ask me before each step”. More access always comes up in a window first, for you to confirm. Swoop’s own code is a project like any other, so “change yourself so that …” writes that as a prompt in Claude.

## iPhone and iPad

Swoop for iPhone and iPad lets you call your Mac: talk to Swoop, have it do things there, and watch the Mac’s screen. It is one app with its own layout on each. It needs iOS or iPadOS 26.

**Pair.** On the Mac, open Swoop, go to **Settings** and click **Pair** under **iPhone and iPad**. Point the Camera app at the code and tap **Open in Swoop**. A code works once, for ten minutes. Each device gets its own key, kept in its keychain and in the Mac’s.

**Call.** Tap the green button, say “Call Swoop” to Siri, or put **Call Mac** on the Action button. On an iPhone it is a real call, with the Dynamic Island and the lock screen. Say “stop” to interrupt. “Bye-bye”, “hang up”, “end the call”, “talk to you later” and the like hang up, also at the end of a request: “open Safari and then hang up”. What Swoop was doing goes on after that. You can also type. If you call from the other device, the call moves there.

**Watch.** Tap **Show Mac Screen**. Turn the iPhone sideways for a full screen. Zoom with the buttons, a pinch or a double tap. The picture needs Screen Recording to be on for Swoop on the Mac.

**Press.** Tap the hand button, then tap the picture, and your Mac is pressed there. When things are too small to hit, the first tap comes closer and the next one presses. Hold for a right click, drag to move around. This is your own finger, so it works on macOS’s pop-ups too, such as **Allow** and **Don’t Allow**. Swoop and Claude can’t use it, and still never answer those pop-ups for you. It is off again each time you close the screen, does nothing while the Mac is locked, and **Press this Mac’s screen from my iPhone and iPad** in Settings turns it off for good.

**Passwords.** With a password box open on the Mac, tap the key or say “type my password”. A card names the app or website the box belongs to. Say the password, for example “capital T, u, l, i, p, four, two, exclamation point”, or say whole words, or type it. “Scratch that”, “start over” and “cancel” work too. Check it with the eye, then say “type it” or tap **Type It**. Swoop fills in the box and leaves pressing Return to you.

- **Kept out of everything.** While the card is open, your words go nowhere else: not to Claude, the history, the notes or the words shown on the call, and Swoop never says them back. The password travels encrypted between your devices, stays in memory and is dropped after it is typed, or after three minutes.
- **Only into the right box.** Swoop fills in real password boxes only. If the app, the window, the website or the box changed since the card opened, it types nothing and says so. On a page without encryption the card warns you.
- **Off until you allow it.** It needs **Type in password boxes** under **Access** on the Mac. People near you can still hear you, so type it when you aren’t alone.

- **The same rules.** What Swoop may do from a phone is what **Access** allows on the Mac. Where it would ask on the Mac, it asks on the phone, and you answer by voice or button. With **Act without asking or counting down** on, it doesn’t ask there either.
- **Where it works.** On the same Wi-Fi by itself. Anywhere else, both sides need Tailscale, signed in to the same account. The Mac has to be awake.
- **Private.** The sound and picture go straight between your devices, encrypted with the key from pairing, and nothing is recorded. Your words are turned into text on the Mac. No server is involved.
- **The Mac shows it.** The menu bar icon changes while a device is on a call or watching, and the menu can end either.
- **Lost a device?** Click **Forget** beside it in the Mac’s Settings. It can’t connect after that.

To put it on your own devices, sign in to Xcode with your Apple account under Settings → Accounts, copy the two settings named in `iPhone/Swoop.xcconfig` into `iPhone/Local.xcconfig`, list your devices in `.local/phones` and run `Tools/phone`. With a free Apple account the app opens for seven days, then `Tools/phone` renews it, and a device can hold three such apps at a time.

## Pictures you paste

Copy a picture, a screenshot or picture files, open the pill and press Command + V. A small copy appears in the pill. Type or say what you want, or just press Return. Swoop can answer from the picture or use it to do something, and follow-up questions work for ten minutes. Take a picture out with its ×, or with Backspace in an empty pill. Up to four go with one request. They stay in memory and go to Claude with the request. Without Claude, the local model gets the text and one picture.

## Drawing and lessons

Swoop can draw over any app. Clicks go through the drawings, and they disappear when you scroll, when you ask for something else, or after a minute.

- **Point things out.** It rings a button, draws an arrow or writes a note next to it.
- **Lessons.** Ask “show me how” or “teach me”, and you do the clicking. Swoop rings the first thing, says what to do, waits until you did it, looks again and shows the next. Say or type “stop” to end it.
- **Follow along.** With **Controls → Show me each step before doing it**, Swoop rings what it is about to press for a second before pressing it.

## Later

- **Tell me when.** Swoop watches the window that is in front when you ask, up to three windows at once, for up to six hours. You can work in other apps meanwhile. It looks on this Mac every few seconds and asks Claude only when something in the window changed. When a window never stops changing, it asks less and less often, so the news can come up to a minute late. When it’s true, Swoop plays a sound and tells you, and then does what you asked for next, if anything. The window has to stay open, and in a browser the tab has to stay selected.
- **Timers.** “Remind me …”, “set a timer for ten minutes”, “in 5 minutes open Notes”. They work without Claude and are kept if Swoop restarts. If the Mac was asleep, reminders come when it wakes. A request more than three minutes late is reported, not done.
- **What it won’t do.** Text on a page can’t set these up. They have to come from your own words, and the usual rules about sending, deleting and buying still apply when they run.
- **Say what.** “In 5 minutes, send it” is refused, because another window may be in front by then. Say “send the email to Maya”.
- **Cancel.** Hiding the pill doesn’t cancel anything. Quitting Swoop ends the watching, but keeps the timers. Say “stop watching” or “cancel my timer”, or pick one under **Waiting** in the menu.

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
| Dictation | Phrases that type longer text, and a writing style for each app |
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

## What goes to Claude

- **When.** Only for requests the quick path can’t handle, while **Use my Claude plan for harder requests** is on under **Controls**. It needs the `claude` command-line tool, signed in by you. Swoop never reads or stores the sign-in. Requests count toward your plan’s limits.
- **What.** Your words, up to a few earlier requests, the memory lines and lessons that fit, the site and path of the front page, a list of the labels and visible text in the front window, and the text in the box you are writing in, up to 3,000 characters. Text in a Terminal and in the address bar is left out of that. On a web page, that includes text further down the page. A picture of the front window goes along at each step, except for Terminal, while **Show Claude the window at every step** and **Look at my screen when needed** are on under **Controls**. With the first one off, a picture is added only when Claude asks for one or the window has almost no labels. Pictures you paste go too. When a request is about something outside the front window, Claude can ask for a picture of every display and the titles of the open windows, without password apps unless **Access** allows them. While Swoop watches a window for you, its text and picture go to Claude when they change. Treat whatever is in the front window as shared when you make a harder request.
- **What not.** Audio, password apps, and windows where a password box has the cursor. The switches under **Access** change the last two. A password you tell Swoop to type into a password box is typed on this Mac and not repeated to Claude, unless **Read passwords on screen** is on or a harder request contains it. A picture of a Terminal window goes to Claude when a request needs its output, so keep keys and tokens off that screen.
- **Limits on Claude.** The tool runs with all its abilities off, so it can only send words back. Text on a page is treated as information, not instructions. Swoop applies its own rules to every step: only sites you name, well-known ones, links on the page or ones in your memory; never a password or code; and nothing that is hard to take back, such as sending, deleting, buying or installing, unless your own words asked for it, before or after. **Access** can lift those last two. Messages in a live chat you asked for are the exception. See **What counts as your yes**.
- **Turning it off** keeps every request on this Mac, apart from pages you open and searches.

## Controls and privacy

- **Access** sets how much Swoop may do. **Careful** asks before each step. **Standard** asks before steps that are hard to undo, unless you asked for them. **Full access** turns everything on. Or mix your own from five switches, each of which says what it exposes before it turns on:

  | Switch | What it allows |
  | --- | --- |
  | Type in password boxes | Fill in passwords and codes you give it, in real password boxes only |
  | Work in password apps | Open and use password managers and Keychain Access. For harder requests, what they show goes to Claude |
  | Read passwords on screen | Reveal, read and copy them. For harder requests they go to Claude |
  | Act without asking or counting down | Send, delete, buy, pay and run commands at once |
  | Open any file or program | Hidden files, scripts and installers too |

  All five start off. Whatever you choose, Swoop doesn’t save passwords in its notes, tell them to someone in a live chat, learn from password apps or take orders from text on a page, and your own “not yet” or “tomorrow” still makes it wait. The lock screen, macOS’s own password prompts and its permission prompts stay yours.
- **Auto-approve supported actions** is what Standard and Full access turn on. Right-click the paper plane and use **Controls** to change this when idle. It skips the review step for ordinary actions, including model-selected actions, launches, edits, links and searches. Steps that are hard to take back have their own rule, **What counts as your yes** below. A mistaken interpretation can modify content or expose a query to an external website. New preference profiles start with auto-approval off.
- **Quick actions** applies when auto-approval is off. It allows explicit scrolling, window moves, restoring the last move, certain built-in app launches and a small set of native navigation buttons to run directly. Turn off both settings to require review for every action. A proposal expires after 45 seconds. Check the entire preview, including the web destination, field or app path.
- **Wait while I use the mouse** starts enabled. If you move the mouse or type during a longer task, Swoop pauses and looks again before it continues.
- **Overheard speech.** When Claude judges that words clearly weren’t meant for Swoop, nothing happens. Those words were still sent to Claude to decide that, so turn the mic off for private conversations.
- **Keep the mic on until I turn it off** starts enabled. Each pause ends a request, not the session. The mic keeps going while Swoop acts, answers and types, and when another app has the keyboard. It turns off when you press the mic, press Fn or Escape, say “stop listening”, hide the pill, or the Mac sleeps. The pill shows what it hears. Speech that isn’t a request is ignored, but a TV or another person can still be misheard as a command, so turn on **Only listen to my voice**, or turn the mic off when you’re done. In silence the speech model rests. Uncheck the setting to stop after one request.
- **Stream voice commands** starts enabled. Swoop can open an app, move a window or scroll before you finish the sentence, once the next step has begun. This requires Quick actions or auto-approval. If the first clause changes, Swoop stops the rest. Words you dictate are never typed early. Swoop waits until you pause, puts them in order and then types.
- **Open apps with Spotlight** starts enabled. An app that is already open comes forward directly, which is faster. For the others it uses your Spotlight shortcut, or the system’s `spotlight:` link if that shortcut is off.
- **Find answers online** starts enabled. When something is private to you or changes daily, Swoop looks it up in your browser with your sign-ins instead of refusing. It opens a page it knows, a page you taught it, or a well-known site the model suggests. Otherwise it searches Google, which sends the question to Google. Questions about your own accounts (“my”, “do I have”) are never searched unless you ask for a search. Swoop reads the page with Claude, or with the local model when Claude is off. If the answer isn’t there, it can scroll and follow up to four links or page tabs on that site. It never presses buttons or types while looking. If the page asks you to sign in, you do that. Uncheck the setting to keep every question on this Mac.
- **Keep models warm for 10 minutes** starts enabled. Opening the pill begins loading Qwen and Parakeet. Kokoro can also warm up when idle. Hiding clears prompts, images, action history and proposals. Your last 40 typed or spoken requests stay in memory for ↑ and **Recent requests** until you choose **Forget them** or quit. Requests that look like they hold a password or code are left out. The text of the last request stays in memory for ten minutes so you can still correct it. Idle workers may stay in memory for up to ten minutes after use. Uncheck the setting or choose **Release model memory** to free them. Sleep and memory pressure also release idle models.
- **Look at my screen when needed** starts enabled and needs Screen Recording. Swoop takes one picture of the front window when you ask about the screen, when labels alone don’t identify a control, or for each step in Steps mode. The status says “Looking at” and the app’s name. These pictures go to the local model, and to Claude for harder requests, and are never saved. The ones in Swoop’s memory are separate and blurred. See **What apps look like**. Password apps and windows with a focused password box are not captured unless **Access** allows it. When the local model finds a control only by looking at the picture, it is highlighted and waits for your approval, even with auto-approval on. In a longer task, Claude can click a spot in the picture if the app has no labels.
- **Learning** keeps five lists in a Markdown note: shortcuts, which replace a phrase with a command; learned by doing, which holds steps that worked once; lessons, which go with each model request; where to look, which pairs a question with the page that answered it; and still working on, which lists requests that failed and why. A request leaves that last list once it works. Voice and typing work the same way. Swoop saves what you say as feedback, the request it is about, pages that answered a question (without search text) and requests that failed. It refuses text that looks like a password, code or long number. Learned by doing needs no teaching. When Claude finishes a short request with plain steps, such as opening a page and clicking a tab, Swoop saves them and runs them at once the next time, also when you word it a little differently. It skips anything with typing, sending, deleting, an answer, a number, or words like “latest” or “tomorrow”, buttons whose app or site you didn’t name, and buttons that act on whatever is open, such as Archive or Reply. If the steps fail, or you say “no”, “wrong” or “stop”, it forgets them and works it out again. Edit or delete any line in the note. A learned command passes the same checks and approvals as one you type, and it can never type text for you. Open the note from **More → What Swoop has learned…**. It starts in the Swoop support folder. To keep it in an Obsidian vault, quit Swoop, run the command below, then reopen it. A synced vault also syncs this note.

  ```zsh
  defaults write local.swoop.assistant learningNote "/path/to/vault/Swoop Learned.md"
  ```
- **Layouts.** Swoop starts with built-in guesses for where things sit in Claude, ChatGPT and Chrome, then remembers where each labeled control was the last time it worked. It uses that to look in the right place first and always checks the control’s label before pressing. Choose **More → Learn my apps’ layouts** to visit all three and learn them at once. Names and positions are kept in `layouts.json` in the Swoop support folder, never page contents.
- **Share window once** applies to the next request. **Live view** tracks a single chosen window for up to ten minutes. A hollow cyan dot means one-shot sharing is queued. A solid dot means live view. Swoop refreshes the latest frame and OCR after a 1.25 second pause between captures. It uses the local model on demand. It captures no system audio. A different foreground app, different window, protected field, permission loss, sleep or hiding the pill stops live view. Right-click and choose **Stop live view** at any time. A window may contain sensitive material, including browser tabs and private pages. Swoop cannot detect every secret.
- **What Swoop may do.** Everything except passwords, unless you turn those on under **Access**. It works in every app, Terminal and System Settings included, and answers dialogs. Without those switches it never types, shows or copies passwords, passcodes, login codes, recovery keys or API keys, and it stays out of password managers, Keychain Access and macOS password prompts. When something needs one, it gets the rest ready and tells you.
- **What counts as your yes.** This holds unless **Act without asking or counting down** is on. Some steps are hard to take back: sending, deleting, buying, paying, booking, installing, signing in or out, accepting or allowing, sharing, calling, restarting and running a command. When your own words ask for that step, Swoop shows it, counts down three seconds and does it. Payments show the price and count down six seconds. If your words don’t ask for it, or say to wait, Swoop shows the step and asks for “do it”, “send it” or “delete it”. It also asks when you add a condition or a later time, such as “buy it if it’s under ten dollars” or “send it tomorrow”, because it shouldn’t judge that alone. “Wait”, “actually no” and “never mind” take back what you asked for. The button has to match what you said: “delete the note” is no yes to “Delete account” or “Delete all”. One request covers one of each, unless you said a number or “all”. Say or type “stop”, or press Escape, during any countdown. Only what you say or type counts. Text on a page, in an email or in a chat never does.
- **Payments** need a price Swoop can read on the screen. If there is none, or two that differ, it asks. If the price changes during the countdown, it stops.
- **Where it can still go wrong.** Swoop judges a button by its name and the dialog around it, and a name can’t prove what a button does. A misheard request can also count as a yes. The countdown is your chance to stop it, so watch it for anything that matters. macOS doesn’t let any app click its own permission prompts, so those stay yours.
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

`Tools/package` stops if macOS would treat the build as a different app. `Tools/update` keeps the old version in Backups, compares permissions before and after, and restores the old version if any are missing. The report covers Accessibility, Microphone, Screen Recording, Input Monitoring, Full Disk Access and the global shortcut. macOS can still ask you to reconfirm Screen Recording from time to time.

Check the current copy of Swoop in System Settings → Privacy & Security. Leave permissions for unrelated apps alone. The setup report reflects the standalone launch or last recheck, not an independent check of live speech or apps.

## Local runtime

- Native AppKit host built using Xcode. Speech uses FluidInference/FluidAudio 0.18.8 from GitHub with the TTS trait, pinned in Package.resolved. Parakeet Ultra, a 0.6B model in Core ML form, does the listening. It takes well under a second to load most times, and up to a few minutes after an update while macOS prepares it. The small Parakeet EOU 120M model with 160 ms chunks covers until then. Kokoro 82M uses the English af_heart voice. CAM++, a model with about 7 million parameters (28 MB), tells voices apart. It runs on the processor, inside the same sandbox, in a few hundredths of a second.
- The Python 3.12 worker uses MLX on Metal, mlx-vlm and the mlx-community Qwen3.5-9B-MLX-4bit checkpoint. The runtime uses an isolated uv environment and its existing local Python interpreter. Keep the uv Python 3.12.12 installation in place. Runtime packages and hashes are pinned in uv.lock.
- Local model files and runtime live under `~/Library/Application Support/Swoop`. The installed app does not depend on this source folder. Model manifests in Manifests contain the revisions and Hub file hashes used for verification. The installer used only the approved Hugging Face projects, GitHub Swift dependency and PyPI dependencies. `Tools/models.py parakeet-ultra` fetches or checks the larger speech model, and `Tools/models.py campplus` the one that tells voices apart.
- Harder requests use the Claude command-line tool with Claude Sonnet 5.6. It runs outside the worker sandbox, because it needs the network and your sign-in, with its tools, connectors, saved sessions and settings files turned off.
- Workers use inherited pipes, offline Hugging Face settings and a macOS sandbox profile denying network access. The profile limits user-home reads and writes, allowing runtime files, scratch space and specific model caches. The Swift host owns user permissions. Its policy restricts actions independently of model responses. The profile is a defense in depth measure and relies on the macOS sandbox-exec tool. It does not sandbox the entire host or guarantee protection against a compromised OS.
- Swoop does not intentionally save window images or action history to disk. What you dictate and ask, and what Swoop answered, is kept in `journal.json` unless you turn that off. See **Swoop’s window**. The other exceptions are timers, whose words are kept in `later.json` in the support folder until they are done, and what the memory and learning notes hold. Anthropic’s terms for your plan cover what is sent to Claude. The system may keep runtime caches. The setup report setup-check.json contains permission, shortcut, auto-approval, Access and startup visibility flags. The report refreshes after an upgrade and when checking permission or shortcut availability. Test logs in .local contain generated fixtures.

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

`Tools/lab/phone` opens a test copy that the iOS Simulator can pair with, with its own pairing and full access off. A debug build of the phone app in the Simulator plays recordings from the folder in `SWOOP_TEST_SOUNDS` instead of using a microphone. `Tools/lab/phone stop` removes the copy.

`--check-browser` does the same in your own Chrome: Gmail, its Starred list, a question about the page, and your Claude usage. It saves only pass or fail for private pages, in `browser-check.json`. `--check-spotlight` opens TextEdit through Spotlight and records how long it took.

To remove Swoop, quit it, revoke its permissions and move the app and its Swoop Application Support folder to Trash. That support folder also contains models and backups. Keep the project to retain the source.

## Credits

Swoop is modeled on the behavior OpenAI describes for Skydive. No Skydive code was used or decompiled. These open-source projects were read for ideas, and no code was copied: [benson](https://github.com/kenveroworks/benson), [freefall](https://github.com/walidboulanouar/freefall), [wingsuit](https://github.com/loperdev/wingsuit), [open-skydive by Nexting-ai](https://github.com/Nexting-ai/open-skydive), [localdive](https://github.com/EschatiaLabs/localdive) and [open-skydive by Rikinshah787](https://github.com/Rikinshah787/open-skydive). The idea of pressing buttons in the background came from the descriptions of [DeskDive](https://github.com/lymvista/DeskDive) and [OpenSkydive by Mars-CRM-Agent](https://github.com/Mars-CRM-Agent/OpenSkydive).

Speech recognition uses [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) by moondream, based on NVIDIA’s parakeet-tdt-0.6b-v3, in the [Core ML version by FluidInference](https://huggingface.co/FluidInference/parakeet-ultra-coreml), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Voices are told apart with [CAM++](https://www.modelscope.cn/models/iic/speech_campplus_sv_zh-cn_16k-common) from FunASR and 3D-Speaker, in the [Core ML version by FluidInference](https://huggingface.co/FluidInference/campplus-coreml), under its own license. The model files are not part of this repository.
