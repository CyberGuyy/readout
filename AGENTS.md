# Readout and Dive Radio

Two SwiftUI/AppKit menu bar apps on one shared core. README.md has the layout and build commands.

- Push every change as soon as it's made: commit it, get it onto `main`, and push to GitHub without asking. Unless told otherwise, "merge" means onto `main` on the public GitHub page, not just the local copy. The repo is public, so read the diff for keys, personal details and client names first.
- Shared behaviour goes in `VoiceCore`; the apps never copy from each other.
- Identity: Readout is dark Liquid Glass in black and white, like iOS, in the system font, with a grey marker. Glass goes on controls only, with a mid-grey tint: clear glass is invisible over a black page, and white text needs it over a white one. Dive Radio is purple; Skydive's saved instructions look for "a purple outline", so its colour and slash commands are an interface.
- Readout is for people with ADHD, so it must not distract. Its player is one dot and never shows the words: those are on the page, with the marker on them. Nothing moves except the marker, which steps and never slides, and the dot's ring. Controls come out beside the dot only under the pointer, and its window never changes size: growing it threw the dot sideways.
- A voice's tone starts over with every request, and each clip ends in up to 0.7 seconds of silence. So lines are joined into passages (`Script.gather`), and that silence is cut (`Clip.add`). Keep requests few.
- How things are said has two steps: `Script.aloud` turns layout into sentences, which the marker follows, then `Pronounce` spells them out for the voice only.
- When David says something sounded wrong, start with the recordings in `~/Library/Application Support/Readout/Recordings`: what was heard, and a text file with the voice, the exact words it was given and any failure. They hold his private messages, so never commit them or quote them in this public repo.
- Look and feel: only the words the screen needs, in the ones everyone uses ("13 Jan" beside a reset icon, not "back to full on 13 January"), and no explanatory footnotes. Full-white text, state shown by fill and shape rather than status text, short fades instead of springs, Reduce Motion respected.
- `./build.sh` replaces the installed apps and restarts any that were running. `./build.sh test` is silent and leaves them alone; its app part needs T3 Code open on a conversation and shows the dot and marker for a few seconds, so ask before running it while someone is working. The other parts must stay off screen: macOS pushes titled windows back on.
- `READOUT_SHOTS=<folder>` or `RADIO_SHOTS=<folder>` with `./build.sh test` saves pictures of the UI. Only the window server draws glass, so Readout's need Screen Recording and a window with one pixel on the screen.
- Keep `signing/`: macOS ties Readout's Accessibility permission to that certificate. Losing it means granting it again.
- ElevenLabs voices spend real credits. Checks use a few hundred characters a run.
