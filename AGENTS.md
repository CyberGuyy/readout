# Readout and Dive Radio

Two SwiftUI/AppKit menu bar apps on one shared core. README.md has the layout and build commands.

- Shared behaviour goes in `VoiceCore`; the apps never copy from each other.
- Identity: Readout is dark Liquid Glass with one soft sea-glass green, in the system font. Dive Radio is purple; Skydive's saved instructions look for "a purple outline", so its colour and slash commands are an interface.
- Readout is for people with ADHD, so it must not distract. At rest it shows one button and the words. Nothing moves except the word marker, which steps and never slides, and the thin progress ring. Controls come out only under the pointer.
- Look and feel: full-white text, state shown by fill and shape rather than status text, short fades instead of springs, Reduce Motion respected.
- `./build.sh` replaces the installed apps and restarts any that were running. `./build.sh test` is silent and leaves them alone; its app part needs T3 Code open on a conversation.
- `READOUT_SHOTS=<folder>` or `RADIO_SHOTS=<folder>` with `./build.sh test` saves pictures of the UI. Readout's need Screen Recording, because only the window server can draw glass.
- Keep `signing/`: macOS ties Readout's Accessibility permission to that certificate. Losing it means granting it again.
- ElevenLabs voices spend real credits. Checks use a few hundred characters a run.
