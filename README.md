# claude-cat

A little cat for your Mac that tells you when a [Claude Code](https://claude.com/claude-code) session needs you.

It lives in the notch. When a session is waiting for your answer, the cat drops down, waves and shows which one. Click it to go straight there.

<p align="center"><img src="docs/demo.gif" width="480" alt="The cat types on a laptop, then waves with a banner that says Weekend trip plan, Needs you"></p>

## What it does

**Tells you when you're needed.** The alert stays until you open the session or answer. If you take a while, the cat starts tapping on the glass.

<p align="center"><img src="docs/notch-needs-you.png" width="450" alt="The cat waving under the notch beside the words Fix checkout bug, Needs you"></p>

**Shows all your active sessions.** Hover to see what needs you, what just finished and what is still working. Click any of them to open it. Sessions on [other computers](#sessions-on-other-computers) and [Google Antigravity](#antigravity) conversations can join the list too.

<p align="center"><img src="docs/notch-list.png" width="450" alt="A list under the notch: Fix checkout bug, Needs you. Tokyo trip itinerary, Done. Landing page redesign, Working"></p>

**Keeps you company.** While Claude works, the cat works too. When nothing is running, it sleeps.

| | | | | | |
|:-:|:-:|:-:|:-:|:-:|:-:|
| <img src="docs/mood-typing.png" width="120" alt="Cat typing on a laptop"> | <img src="docs/mood-thinking.png" width="120" alt="Cat with a paw on its chin"> | <img src="docs/mood-idea.png" width="120" alt="Cat under a light bulb"> | <img src="docs/mood-reading.png" width="120" alt="Cat reading a book"> | <img src="docs/mood-sipping.png" width="120" alt="Cat holding a mug"> | <img src="docs/mood-asleep.png" width="120" alt="Cat asleep"> |
| Typing | Thinking | Idea | Reading | Tea break | Asleep |

## Install

You need macOS 14 or later, Claude Code, and Apple's developer tools with Swift 5.10 or later. If you don't have the tools, run `xcode-select --install`.

Download this repo, then run this in its folder:

```bash
./build.sh
```

That builds the app on your Mac and puts it in the `Applications` folder inside your home folder. Then open it:

```bash
open ~/Applications/claude-cat.app
```

To start it whenever you log in, right-click the cat and choose **Open at Login**.

A notch isn't required. On a Mac without one, the cat sits at the top middle of the screen. So far it has only been tested on one Apple silicon Mac with a notch, running macOS 27.

## Sessions on other computers

claude-cat can also watch Claude Code on computers you reach with SSH. Right-click the cat, choose **SSH Hosts…** and type what you would put after `ssh`, such as `devbox` or `me@example.com`. Put commas between several.

Their sessions join the list with a terminal icon and the computer's name in front.

<p align="center"><img src="docs/notch-ssh.png" width="450" alt="A list under the notch, with a terminal icon before two of the names: devbox: Fix checkout bug, Needs you. Tokyo trip itinerary, Done. devbox: Landing page redesign, Working"></p>

- Each computer has to let you in without asking anything, so use an SSH key, and connect once in a terminal first to accept the computer's own key. Nothing needs installing on it.
- If the cat can't check a computer, the list says so. Right-click the cat to see why.
- Clicking a session opens it if the Claude app on this Mac has it. For one in a terminal, it brings forward the terminal app connected to that computer, as long as you connected with the same name you gave the cat. Failing that, it opens the session through Remote Control, if that is on.
- If there is no way to reach it from this Mac, the cat says "Open this one on devbox". A session that a script started with `claude -p` has no window anywhere, so it says "Runs in the background on devbox".
- Sessions that one of your sessions starts, as a script with `claude -p` can, aren't listed. The one that started them counts as working while any of them is.

## Antigravity

If you use [Google Antigravity](https://antigravity.google), its conversations join the list by themselves, with its logo in front. There is nothing to set up.

- Clicking one brings Antigravity to the front. Antigravity has no link to a single conversation, so you pick it there.
- The logo comes from the Antigravity app on your Mac. It isn't part of this repo.
- A conversation counts as working or waiting while any helper it started is.

## Using it

| Do this | To get this |
|---|---|
| Hover | The list of sessions |
| Click the cat or its banner | Open the session it is showing, or the Claude app if there is none |
| Click a session in the list | Open that session |
| Click the full-size cat | The same, plus hearts |
| Drag it out of the notch | A full-size cat that floats anywhere |
| Drag it back to the notch | Tucked away again |
| Right-click | Dock in Notch, Mute for 1 Hour, Open at Login, SSH Hosts, Quit |

Sessions in the Claude desktop app, and ones you started through Remote Control, open directly. For sessions in a terminal or in Antigravity, the cat brings that app to the front.

## Privacy

claude-cat never opens your chats, and it only goes online if you add SSH hosts. It reads two kinds of small status files that Claude keeps on your Mac:

- `~/.claude/sessions/<pid>.json`, for each session's name, status and IDs.
- The Claude app's own record of each open session, in `~/Library/Application Support/Claude/claude-code-sessions`. It keeps three things from it: whether the last reply ended with a question, when that reply ended, and when you last looked.

If you use Antigravity, the cat also reads its summary of your conversations, `~/.gemini/antigravity/conversation_summaries.db`: each one's name, folder and status, and whether a step is waiting for you. That file also holds a search index of what was said, which the cat never reads.

If you add SSH hosts, it keeps one connection open to each, using your Mac's own `ssh` and its settings. Over it, the cat reads that computer's `~/.claude/sessions/<pid>.json` files every two seconds, and checks which of those sessions started which. It changes nothing there and contacts nobody else.

The only things it saves are the cat's position, whether it is in the notch, and your list of SSH hosts.

Session names do appear on screen, so quit the cat before you share your screen if they are private.

## Good to know

- Neither Claude nor Antigravity documents these files, so an update could change them. If the cat can't read your Claude sessions, it looks confused and says so. If it can't read Antigravity, the list says so.
- In a terminal session, a reply that ends with a plain question shows as "Done". Permission requests and pop-up questions still show as "Needs you".
- Sessions running in the cloud don't show up. Sessions on your own servers do, once you add them under **SSH Hosts…**.
- "Done" banners are skipped while the app the session is in, Claude or Antigravity, is in front.
- In Antigravity, a reply that ends with a plain question shows as "Done". Anything that waits for your approval shows as "Needs you".

## Uninstall

Right-click the cat, turn off **Open at Login** and choose **Quit claude-cat**. Then delete `claude-cat.app` from the `Applications` folder in your home folder.

## Working on the code

It's written in Swift and AppKit, with no other packages.

- `swift test` runs the checks. This needs the full Xcode app.
- Quit claude-cat before running `./build.sh` again.
- `Sources/MochiCore` reads sessions, here, over SSH (`SSH.swift`) and in Antigravity (`Antigravity.swift`), and decides the mood. `Sources/MochiPet` draws the cat and handles the mouse. Mochi is the cat's original name.
- Movements are in `Loops.swift` (full size) and `Tiny.swift` (in the notch). `Director.swift` picks which one plays.
- Faces come from `art/mochi_faces.py`. After changing it, run `python3 art/make_faces.py`.
- These help with checking:

```bash
CAT="$HOME/Applications/claude-cat.app/Contents/MacOS/claude-cat"
"$CAT" --list              # what the cat sees right now
"$CAT" --pictures FOLDER   # draw every state to image files
"$CAT" --login on          # or off, or leave blank to check
```

## License

[MIT](LICENSE)

---

A personal project, not made or endorsed by Anthropic or Google. Claude is a trademark of Anthropic, and Antigravity of Google.
