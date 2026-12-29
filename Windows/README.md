# Swoop for Windows

The first piece of Swoop for a Windows PC. It runs on the PC, and Swoop on another device controls it over the same encrypted connection the iPhone app uses.

**It has not run on a Windows PC yet.** The connection, pairing and requests are tested on a Mac. Everything in `src/windows.js` still has to be tried on the PC.

## What works

- Pairing with a link that works once, for ten minutes. Without the shared secret there is no connection.
- “Open Notepad and github.com”: apps from the Start menu, and websites. If one part isn’t clear, nothing opens.
- Any question, answered by Claude Code on the PC. Claude gets no tools, so it can answer but not touch the PC.
- Stop, more than one paired device, and unpairing.

## Not there yet

- Seeing the PC’s screen, clicking, typing and speech on the PC.
- The phone app can’t switch between computers.
- A window or tray icon, starting with Windows, and an installer.

## On the PC

It needs Node.js 20 or newer, and Claude Code from its Windows installer (not npm), signed in. It uses no other packages.

1. Copy this folder to the PC.
2. Run `node src/main.js` in it. Windows asks whether Node may use the network. Allow private networks only.
3. It prints a pairing link. Later, `node src/main.js --pair` prints a new one.
4. On the Mac, with Swoop 4.7.0 or newer, open **Computers** in Swoop’s window and paste the link.

Paired devices are kept in `%LOCALAPPDATA%\Swoop\devices.bin`, encrypted by Windows for that user.

## Tests

`node --test` in this folder. They run on any computer.

| File | What it does |
| --- | --- |
| `src/packets.js` | What the devices send each other, as in `Sources/Policy/Link/Wire.swift` and `Messages.swift` |
| `src/pairing.js` | The pairing link, as in `Sources/Policy/Link/Pairing.swift` |
| `src/host.js` | The connection for paired devices |
| `src/brain.js` | What to do with a request |
| `src/windows.js` | The only part that needs Windows |
