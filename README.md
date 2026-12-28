# Drip

A small floating player for macOS that turns the album cover of whatever Spotify is playing into something that moves with the music. There are 32 themes, and 12 of them you can play with using the mouse.

![Jelly, Marbles, Hole and Plasma](docs/drip.gif)

![The player, and the options with both pages of themes](docs/app.png)

## What it does

- **Listens to the song, not the microphone.** It taps Spotify's own sound and picks out kicks, snares, hi-hats, tempo, build-ups and drops as they happen.
- **12 themes to play with.** Poke jelly, slice the cover in half, knock marbles about, stir wet paint, drag a black hole around, strum strings, play brick breaker, wipe a fogged window, aim a torch, stroke fur, or draw lightning. Left alone, each one plays itself in time with the music.
- **20 themes to watch.** Vinyl record, lava lamp, planet, city, liquid chrome, neon, comic book and more.
- **Lyrics** set as big type and thrown around by the beat, word by word where the timing is known. Off until you switch them on.
- **Cover-aware.** Colours come from the album art, and the subject of the cover can pop out in front of the rest.
- **A game on top.** Click along to the beat for combos, levels and rare cover finishes. One switch turns it all off.
- **Player, mini bar, full screen or live wallpaper.**

![All 32 themes](docs/themes.png)

*The cover art and song name in these pictures were made for this page.*

## Install

You need an Apple silicon Mac on macOS 14.2 or later, the Spotify desktop app, and Apple's command line tools (`xcode-select --install`).

```bash
git clone https://github.com/AL-4N/Drip.git
cd Drip
./build.sh install
open ~/Applications/Drip.app
```

The first time, macOS asks to let Drip control Spotify (to read the song and press play, pause and skip) and to record system audio (to hear the beat).

**Flashing:** some themes flash and flicker with the music. Setting Energy to **Chill** in the options calms them down.

## Keys

Click Drip first, except for the last one, which works from anywhere.

| Key | Does |
|---|---|
| Space | Play or pause |
| ← → | Previous or next song |
| ↑ ↓ | Volume |
| B | Tap along to the beat |
| D | Back to the drop |
| T | Next theme |
| H | Heart this theme |
| L | Lyrics |
| M | Mini bar |
| F | Full screen |
| O | Options |
| ⌃⌥⌘D | Show or hide Drip |

## Privacy

There's no account, no login and no tracking.

- Sound is analysed as it plays, and only a fraction of a second is ever held in memory.
- With lyrics on, the song's title, artist and length are sent to [lrclib.net](https://lrclib.net) to find the words.
- Cover art is downloaded from the address Spotify gives for it.
- Scores are kept in one file on your Mac.

## How it works

It's written in Swift and Metal with AppKit, and uses no third-party libraries.

| Part | Files |
|---|---|
| Hearing: turns sound into hits, tempo and song shape | `SoundTap.swift`, `Listener.swift` |
| Drawing: every theme is a function from a point to a colour, run as a compute shader | `Renderer.swift`, `Themes.metal`, `Play.metal`, `Finish.metal` |
| Playing: the rules and physics behind the 12 interactive themes | `Toys.swift`, `Toys.metal` |
| Words and sparks: thousands of small pieces placed by the GPU | `Verse.swift`, `Sparks.swift`, `Overlay.metal` |
| Spotify: plain Apple events, no web API | `Spotify.swift` |
| Windows and controls | `App.swift`, `Stage.swift`, `Face.swift`, `Sidebar.swift` |

A few things that took some care:

- **Light on memory.** Using only compute passes, and never a render pass, saves a flat 50 MB or so. Drip sits at about 75 to 90 MB, measured in a small window on an M4.
- **One job per frame.** The player, the glow round it and the theme previews share one clock and go to the GPU together, which costs less than each keeping its own time. That comes to about 6% of one core at 60 fps.
- **It makes room for games.** With a game in front it draws 30 pictures a second instead of 60, for under 4% of a core. There's a switch for it.
- **It stops when nothing moves.** Pause the music and drawing stops entirely, within ten seconds at most.
- **It never steals the keyboard.** The windows refuse focus until you click them, so Drip can sit over a game.

---

Drip is a personal project and isn't affiliated with or endorsed by Spotify.
