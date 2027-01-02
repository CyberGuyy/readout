# Readout and Dive Radio

Readout and Dive Radio are two Mac menu bar apps that read text aloud. Choose a voice in either app and both will use it, each at its own speed.

## About Readout

Readout is for anyone who finds it easier to follow a long passage when they can hear it as they read. It reads a chat reply, the main text of a window or a passage you select.

In supported apps, Readout marks each word or paragraph as it reads so you can keep your place on the page. You can also switch apps and keep listening.

![Readout's player: a small round button with a progress ring, and the controls that come out beside it](assets/player.png)

Press **Option + R** to start, and again to pause. Point at the dot to go back, skip or change the speed.

Select a passage to hear just that part. Otherwise Readout looks for the latest visible reply in a chat, or an older one if you’ve scrolled back and it fills the window. Elsewhere it looks for the main text of the window.

## About Dive Radio

Dive Radio lets you hear from Skydive while you’re away from the screen. Skydive is an OpenAI agent in the ChatGPT app that can use your keyboard.

Skydive can type into Dive Radio to tell you when it’s finished, ask you a question or let you know something went wrong. It can also save notes and write longer answers to files on your Mac.

<img src="assets/radio.png" width="400" alt="Dive Radio's window: a saved note, two spoken messages with the current word marked, and the box Skydive types into">

Press **Option + S** to go to the box. [Using Dive Radio](#using-dive-radio) has the commands.

Each app works on its own without an API key. When one speaks, the other pauses and then carries on.

## Build and install

There’s no prebuilt download. You need macOS 26 or later, Xcode at `/Applications/Xcode.app` with Swift 6.2 or later, and internet access for the first build. FluidAudio warns that the default voice can crash on macOS 26.4 and 26.5, and that 26.6 fixes it.

`./build.sh` **replaces both apps in `~/Applications`** and restarts any that were running. To install just one, use `./build.sh readout` or `./build.sh radio`.

```sh
git clone https://github.com/CyberGuyy/readout.git
cd readout
./build.sh
open ~/Applications/Readout.app
```

The first build downloads FluidAudio into `vendor/` and creates a local signing certificate in `signing/`. Keep `signing/` private and in place so Readout keeps its Accessibility permission across builds.

### First read

1. In Readout’s **Settings → General**, click **Turn on** beside **Accessibility**. Allow Readout in System Settings so it can find text, selections and word positions in other apps.
2. Select a sentence on this page and press **Option + R** or click Readout in the menu bar.
3. If an app hides its text, you can turn on **Screen Recording** in the same settings. Readout recognises text from a picture of that window. The picture stays on your Mac.

The player is one small dot, and its ring shows how far along it is. Click it to pause, point at it for the other controls, and drag it wherever you like.

To read from a different word, hold **Option** while Readout is active and click the word. In a chat, that works on older messages too.

Readout marks each word in the original window if the app tells it where they are. Some apps only give it the paragraph. The marker moves with the page as you scroll. Selections and text recognised from pictures are read without a marker. Change the marker or turn it off in **Settings → Follow along**.

Readout says what the layout shows. “2. Margin” becomes “Number two: Margin”, a list of short items becomes one sentence, and table cells are read with their column names. Pictures are announced as “Image 1” with their caption, and the marker goes round the picture. In T3 Code it also reads a page the agent made for the reply.

Readout reads up to 20,000 characters at a time. It shortens links and file paths and announces long code blocks without reading them line by line.

## Using Dive Radio

Open `~/Applications/Dive Radio.app`, press **Option + S**, type a sentence and press **Return** to hear it.

| Type and press Return | What happens |
| --- | --- |
| `/note Buy oat milk` | Adds the time and note to today’s Markdown file in `~/Dive Radio/Notes`. |
| `/file Packing list.md` | Opens a file in `~/Dive Radio/Files`. Each Return saves another line. |
| `/done` on a line of its own | Finishes the file and returns to speech. |
| `/stop` | Stops the voice. |

To teach Skydive these commands, click **Copy instructions** in Dive Radio’s **Settings → Skydive**. Paste them into **Skydive settings → Custom instructions → Edit** in ChatGPT.

## Voices and privacy

Right-click either menu bar icon and open **Settings → Voice**. There’s one voice for both apps: change it in either and the other follows straight away. Each keeps its own speed. If an online voice fails, both apps try Kokoro and then the Mac’s voice.

| Voice | Where the text goes |
| --- | --- |
| **Kokoro** (default) | Stays on your Mac. FluidAudio downloads the model and voice files as needed. All eight voices here are English only. |
| **Mac voice** | Goes to the local macOS speech synthesiser. For other languages, choose **Mac voice** under **Backup**. It looks for a matching installed voice. |
| **ElevenLabs** | ElevenLabs gets each passage plus up to 300 characters from each neighbouring passage for context. |
| **Grok** | xAI gets each passage without the extra context. |

Readout keeps a recording of everything it reads for 30 days, so if something sounds wrong you can find it again. Each one is a sound file with a text file beside it, which says what each voice was given and when. They stay on your Mac, in `~/Library/Application Support/Readout/Recordings`. Right-click the menu bar icon and choose **Show recordings** to open the folder, or turn them off in **Settings → General**.

Online voices can cost credits, even for previews. Requests include your API key, voice choice and speed. Text goes in passages of up to 600 characters, because a voice only keeps its tone within one. Both apps prepare the next passage or two ahead, so you can be charged for words you never hear.

Dive Radio reads notes aloud by default. It also announces the file name and line count when you finish a file. An online voice receives those words too. Saving a file doesn’t send its contents to the voice provider.

### ElevenLabs

Both apps read the key only from `~/.config/mythic/mythic.env`. Create or edit it in Terminal.

```sh
mkdir -p ~/.config/mythic
touch ~/.config/mythic/mythic.env
chmod 600 ~/.config/mythic/mythic.env
nano ~/.config/mythic/mythic.env
```

Add or update this line with your key.

```text
ELEVENLABS_API_KEY=your_key_here
```

Press **Control + O**, **Return**, then **Control + X**. Quit and reopen the apps. With a key present, **Settings → Voice** fetches your voice list from ElevenLabs.

The model is shown beside each voice’s name. ElevenLabs voices come on **v4 Turbo** and on the older **Flash v2.5**. Switch the one you’re using with **Model**, or play both from the list. **Sort by** puts the list in order of name or model. Both cost the same.

Below the list you can see how much of your plan is left and when it resets. The white line is how much of the time is left: if the bar reaches past it, your credits will last. If your key is restricted, edit it at ElevenLabs and allow **User: Read**.

### Grok

In Readout’s **Settings → General → Grok voices**, paste an xAI key and click **Save**. Readout checks it with xAI and stores it in Keychain. Choose a Grok voice under **Voice**.

## Layout

Two SwiftUI and AppKit apps share one Swift package.

```text
Sources/Readout/    Text selection, screen reading, word marker and player
Sources/DiveRadio/  Window, notes, files and instructions for Skydive
Sources/VoiceCore/  Shared voices, pronunciation, timing, playback and controls
assets/             Screenshots, app icons and icon drawing code
```

## Checks

```sh
./build.sh test            # both apps, with audio muted
./build.sh test readout    # Readout only
./build.sh test radio      # Dive Radio only
OFFLINE=1 ./build.sh test  # simulate ElevenLabs speech
```

To hear what Readout would say for a piece of Markdown, build the checks and run `.build/checks/debug/Readout --record reply.md sound.wav`. It uses ElevenLabs credits unless you set `VOICE=kokoro`.

Checks leave the installed apps alone. They skip the full Readout app check unless it has Accessibility access and T3 Code is open on a conversation with nothing selected.

Regular checks can spend ElevenLabs credits. `OFFLINE=1` replaces only the ElevenLabs speech stream. Some Readout checks still expect a key in the file. Dive Radio checks can still use Grok if Readout has a Grok voice selected.
