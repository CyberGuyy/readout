# Readout and Dive Radio

Two Mac apps that share one voice.

![Readout](assets/player.png)

**Readout** reads the message in front of you out loud. Press ⌥R in any app, or click its icon in the menu bar. It finds the agent's latest reply (or the text you selected), says it, and marks each word on screen as it goes. Press again to pause.

**Dive Radio** is a small window where OpenAI Skydive speaks to you, takes notes and makes files. ⌥S goes to its box. Notes and files land in `~/Dive Radio`.

Only one of them talks at a time: when one starts, the other pauses and then carries on.

## Build

```sh
./build.sh                # build and install both in ~/Applications
./build.sh readout        # or just one: readout, radio
./build.sh test           # silent checks, about a minute
OFFLINE=1 ./build.sh test # the same without spending ElevenLabs credits
```

Needs Xcode and macOS 26. The first build fetches the free on-device voice library into `vendor/`.

Readout needs Accessibility permission to see text, and Screen Recording only for apps that hide theirs.

## Voices

- **Kokoro**: free, runs on this Mac, English only.
- **ElevenLabs**: uses `ELEVENLABS_API_KEY` from `~/.config/mythic/mythic.env`.
- **Grok**: add an xAI key in Readout's settings. It's kept in the Keychain.
- **The Mac's own voice**: the fallback, and the one for other languages without a key.

## Where things are

| | |
|---|---|
| `Sources/VoiceCore` | Shared: player, voices, wording, word timings, shortcut, controls |
| `Sources/Readout` | Finding what to read, the on-screen marker, the player strip |
| `Sources/DiveRadio` | The window, notes, files, Skydive's instructions |
| `assets` | Code that draws the two app icons |
| `signing` | The local certificate. Not in Git |
