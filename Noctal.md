# Everything Noctal does, and where it is in Swoop

Noctal was an app of its own until Swoop 4.4. This list was made from its code and its windows, version 2.0 (7) on the Mac and the iPhone app.

**Moon** is the icon in the menu bar: click it, or right-click it for its menu. **Settings** opens from it, also with ⌘, in its menu. **Window** is **Keep Awake** in Swoop’s window. **Phone** is the moon at the top of the Swoop app on the iPhone and iPad. Everything with a ✓ can be changed there.

## Keeping the Mac awake

| Feature | Moon | Window | Phone |
| --- | --- | --- | --- |
| Turn it on and off. The moon turns into a sun. By voice too. | ✓ | ✓ | ✓ |
| Until you turn it off | ✓ | ✓ | ✓ |
| For a while, with your own timer lengths | ✓ | ✓ | ✓ |
| Until a time of day | – | ✓ | ✓ |
| Until the week or the five hours of Codex or Claude run low, at a level you pick | ✓ | ✓ | ✓ |
| Until Claude and Codex are both done | ✓ | ✓ | ✓ |
| How long both must be quiet to count as done, 10 seconds to an hour | – | ✓ | ✓ |
| Then put the Mac to sleep | ✓ | ✓ | ✓ |
| Keep the screen on too | ✓ | ✓ | ✓ |
| What it is doing: time left, battery, what is paused, the network | right-click | **Right now** | under the switch |
| Go on after a restart or a crash | by itself | by itself | by itself |
| Lock, unlock, sleep and wake the Mac | – | – | ✓ |

## With the lid closed

| Feature | Settings | Window | Phone |
| --- | --- | --- | --- |
| Turn off the screen and the keyboard light | ✓ | ✓ | ✓ |
| Mute the sound | ✓ | ✓ | ✓ |
| Low Power Mode | ✓ | ✓ | ✓ |
| Pause Docker | – | ✓ | ✓ |
| Pause all other apps | ✓ | ✓ | ✓ |
| Apps to always pause and to never pause | ✓ | ✓ | ✓ |
| **All Apps**, in either list | ✓ | ✓ | ✓ |
| Pick an app that isn’t open, from Applications | ✓ | – | ✓ |
| How bright the Apple logo on the lid is | ✓ | ✓ | ✓ |

**The Apple logo.** On a MacBook Pro whose logo has a light, **Keep the screen on too** also keeps that light on with the lid closed. The screen goes to zero and the keyboard stays dark. Set how bright it is under **Apple logo on the lid**, here or in Wattwind. Both show the same level, because macOS keeps it and not the apps. It counts with the lid open too. With **Follow the screen and the room** on, macOS picks the level, and a closed lid keeps the last one. At 0% the logo is off and stays off. macOS limits the level by the light in the room and only looks again when that light changes, so a big step can take a while to get all the way. The settings then say what it is at. This uses a private part of macOS 27, so an update may end it. The section is gone then, and the lid works as before.

**All Apps** also counts for apps that are installed later. An app that is in the other list by name is left out, so with **All Apps** under **Always pause**, everything under **Never pause** keeps running. It goes for apps in the menu bar too. Apple’s own apps, Swoop and Docker never pause this way. Under **Never pause** it also turns off App Nap, for the apps that are open when Noctal turns on.

## Battery, heat, network

| Feature | Settings | Window | Phone |
| --- | --- | --- | --- |
| Low Power Mode under a level | ✓ | ✓ | ✓ |
| Turn off under a level | ✓ | ✓ | ✓ |
| Protect the Mac from heat | ✓ | ✓ | ✓ |
| Join a hotspot when the Wi-Fi is gone, with its password | ✓ | ✓ | ✓ |
| Type “continue” in tmux panes after an outage, and after how long | ✓ | ✓ | ✓ |
| Open a browser again that slows down pages you don’t see | right-click | ✓ | ✓ |

## General

| Feature | Settings | Window | Phone |
| --- | --- | --- | --- |
| Open at login. Noctal comes with Swoop now. | ✓ | ✓ | ✓ |
| Add and remove timer lengths | ✓ | ✓ | ✓ |
| The usual timer length | – | ✓ | ✓ |

## Usage

**Moon → Usage** is the full page, with everything it had: plans, tokens, costs, chats, models and projects by day, for ChatGPT and Claude, search, **Export CSV**, and reading a ChatGPT or Claude export. The phone has what is left of each plan, a chart of 24 hours or 7 days, and tokens by model and chat. **All usage** there is the full page: the history by day for each plan, kinds of tokens, hours of the day, tables of chats, models, tools and projects with search and **CSV**, and reading an export from the phone’s files. The line under Claude Code that hands its limits to this page is `ClaudeUsage` inside Swoop.

## Chats

**Moon → Chats** is the full window: search, All, Claude, Codex, ChatGPT and Archived, chats by day, read one, open it in its app, show its folder, and sum it up. The phone has the same. It opens a chat or its folder on the Mac, not on the phone, and **Details** there shows what the chat used. Both follow a chat that is still working.

## The old Noctal for iPhone

**Moon → iPhone** shows the code to pair it, copies it, hands it over to a phone nearby, and has the folder for updates away from home, chat titles, reaching the Mac from anywhere, and **Forget**. The switches for titles and reach are in the window and on the phone too.

## What it says

Swoop shows these in its own box now, not as macOS notifications: five minutes left, why it stopped, Low Power Mode on and off and why, joining the hotspot, and anything it couldn’t put back.

## Shortcuts

⌘, opens Noctal’s settings and ⌘Q quits Swoop, both in the menu under a right-click on the moon. ⌘W, ⌘C, ⌘V and the like work in its windows, which they didn’t before. Noctal never had a shortcut that works in other apps.

## From Terminal

Noctal’s old options work with Swoop: `~/Applications/Swoop.app/Contents/MacOS/Swoop --keep-awake-indefinitely`. If Swoop is open already, that one does it. If not, Swoop opens.

| Option | What it does |
| --- | --- |
| `--keep-awake-indefinitely` | Keeps the Mac awake until you turn it off |
| `--keep-awake-until-agents-finish` | Until Claude and Codex are done |
| `--codex-left=20` | Until 20% of Codex’s week is left |
| `--codex-left=20 --or-agents-idle` | Until then, or until Claude and Codex are done |
| `--chats` | Opens **Chats** |
| `--pair-iphone` | Opens the window that pairs the old Noctal phone app |

## Behind the scenes

- A helper looks once a minute whether Swoop is gone and lets the Mac sleep again: `~/Library/LaunchAgents/local.swoop.assistant.backstop.plist`.
- Apps that work for you, such as Claude and Codex, aren’t slowed down in the background (App Nap).
- Settings and what is being changed: `~/Library/Application Support/Insomnia`. Usage: `~/Library/Application Support/AI Usage`. Log: `~/Library/Logs/Insomnia/insomnia.log`.
- The rule that lets it change sleep without a password: `/etc/sudoers.d/insomnia`, see `Tools/awake`.

## Not there any more

- **`install.sh`, `uninstall.sh`.** `Tools/package` and `Tools/awake` do their work. `simulate-lid.sh` is `Tools/lab/lid`.
