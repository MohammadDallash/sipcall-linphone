# sipcall

Place SIP calls from a Mac, a Linux machine or a Windows PC over a free **sip.linphone.org** account, and have
the computer **speak text into the call** — using [baresip](https://github.com/baresip/baresip)
plus a few patches that make it work with Linphone's servers. Built so an AI assistant such as
Claude Code or Codex can **phone you** when it finishes a task or needs you.

```bash
sipcall                              # a normal call: talk through the mic and speaker
sipcall --say "Hello!"               # speak the text; your terminal waits for the call
sipcall --notify "Build finished."   # speak the text in the background; returns at once
```

Both `--say` and `--notify` speak the text into the call and leave the microphone and speaker
off. Use `--say` to try it and watch the call live; use `--notify` from scripts and AI
assistants, which shouldn't wait for the call (it also hangs up by itself after 90 seconds).

## Status

| | |
|---|---|
| Registration over TLS, password in the system's password store | ✅ |
| Encrypted audio (SRTP), HD audio (Opus 48 kHz) | ✅ |
| Calls connect and stay up | ✅ |
| `--say` speech heard on the phone | ✅ most calls |
| Audio quality | ⚠️ ~20% packet loss through Linphone's relay, so some cutting |
| Linux (Debian trixie) | ✅ builds, registers, `--say` call heard clearly (~5% loss) |
| Windows (x64) | ✅ tested: builds, registers over TLS, establishes calls, and sends `--say` audio |

For everyday calls, the official **Linphone app** (`brew install --cask linphone`) sounds
perfect with the same account. `sipcall` is for scripting and for the computer speaking text.

## Requirements

- Two free sip.linphone.org accounts (see [Your two accounts](#your-two-accounts))
- **macOS** on Apple Silicon (the `prebuilt/` binaries are arm64), Homebrew with
  `baresip 4.12.0` (and its `libre 4.12.0`), `opus`; for building from source `cmake`, `pkg-config`
- **Linux**: any distribution with a C compiler, CMake, OpenSSL and Opus; `zsh`, `python3`;
  `espeak-ng` and `sox` for `--say`. baresip itself is built from source (distributions ship
  older versions than the patches are made for)
- **Windows** 10 or 11 (x64): Visual Studio Build Tools (C++), Git and OpenSSL to build; nothing
  extra to run. `--say` uses Windows' built-in speech

## Get the code

```bash
git clone https://github.com/MohammadDallash/sipcall-linphone.git
cd sipcall-linphone
```

The setup steps below run from this folder.

## Your two accounts

`sipcall` needs two free accounts on sip.linphone.org, one for each end of the call. Create
them on linphone.org or in the Linphone app; each has a username and a password you choose.

| | The laptop account | The phone account |
|---|---|---|
| Who uses it | `sipcall` on your computer, to place calls | The Linphone app on your phone, to receive them |
| Example username (used below) | `my-laptop` | `my-phone` |
| Its address | `sip:my-laptop@sip.linphone.org` | `sip:my-phone@sip.linphone.org` |
| Where its password goes | Your computer's password store, once (the setup steps below) | Only the Linphone app on your phone |

In the commands below, replace `my-laptop` and `my-phone` with the usernames you picked, without
`@sip.linphone.org`.

## Setup on macOS

```bash
brew install baresip opus
baresip            # run once so it creates ~/.baresip/config, then type /quit
```

Install with the prebuilt binaries (or run `scripts/build.sh` first to build them yourself):

```bash
scripts/install.sh
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zprofile && source ~/.zprofile
```

Store the **laptop account's** password in the macOS Keychain (it asks for the password; nothing
is shown as you type):

```bash
security add-generic-password -U -s linphone-sip -a my-laptop -w
```

Tell `sipcall` your two usernames: `SIPCALL_USER` is the laptop account it calls from, and
`SIPCALL_TARGET` is the phone account it calls. `~/.zshenv` is read by every zsh script, so this
also works when an AI assistant or another tool runs `sipcall`:

```bash
echo 'export SIPCALL_USER=my-laptop SIPCALL_TARGET=my-phone' >> ~/.zshenv
```

`sipcall` never writes the password to a lasting file: each run builds a throwaway baresip
config in a temp dir and deletes it on exit.

## Setup on Linux

Debian/Ubuntu packages (other distributions have the same under similar names):

```bash
sudo apt install build-essential cmake pkg-config curl patch libssl-dev zlib1g-dev libopus-dev libasound2-dev libpulse-dev zsh python3 espeak-ng sox libsecret-tools
```

Build the patched baresip (a minute or two) and install it with `sipcall`:

```bash
scripts/build.sh && scripts/install.sh
```

This puts baresip in `~/.local/opt/baresip`, `sipcall` in `~/.local/bin`, and creates
`~/.baresip/config`. Add `~/.local/bin` to `PATH` if it isn't there.

Store the **laptop account's** password in the desktop keyring (it asks for the password):

```bash
secret-tool store --label=linphone-sip service linphone-sip account my-laptop
```

On a machine without a keyring (a server, SSH only), use a file only you can read instead:

```bash
mkdir -p ~/.config/sipcall && (umask 077; read -rs 'p?Password: '; print -r -- $p > ~/.config/sipcall/password)
```

(run that line in zsh). `sipcall` tries the keyring first, then that file, and refuses the file
if others can read it.

Tell `sipcall` your two usernames: `SIPCALL_USER` is the laptop account it calls from, and
`SIPCALL_TARGET` is the phone account it calls (`sipcall` is a zsh script, so `~/.zshenv` works
whatever shell you use):

```bash
echo 'export SIPCALL_USER=my-laptop SIPCALL_TARGET=my-phone' >> ~/.zshenv
```

The microphone and speaker go through ALSA (baresip's default); for PulseAudio or PipeWire
desktops, switch `module alsa.so` to `module pulse.so` in `~/.baresip/config` if ALSA's default
device isn't the one you want.

## Setup on Windows

Install the build tools once (in PowerShell or Command Prompt):

```powershell
winget install Microsoft.VisualStudio.2022.BuildTools --override "--quiet --wait --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
winget install Git.Git
winget install ShiningLight.OpenSSL.Dev
```

Then, in this folder, build the patched baresip (a few minutes) and install it with `sipcall`:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build.ps1
powershell -ExecutionPolicy Bypass -File scripts\install.ps1
```

This builds a single static `baresip.exe` with Opus (as upstream does on Windows), puts it in
`%LOCALAPPDATA%\sipcall\baresip`, puts `sipcall` in `%LOCALAPPDATA%\sipcall\bin` and adds that
to your PATH, and creates `%USERPROFILE%\.baresip\config`. Open a new terminal afterwards.

Store the **laptop account's** password in Windows Credential Manager (it asks for the
password):

```powershell
cmdkey /generic:linphone-sip /user:my-laptop /pass
```

Tell `sipcall` your two usernames: `SIPCALL_USER` is the laptop account it calls from, and
`SIPCALL_TARGET` is the phone account it calls (open a new terminal afterwards):

```powershell
setx SIPCALL_USER my-laptop
setx SIPCALL_TARGET my-phone
```

On the first call, Windows Firewall asks whether baresip may use the network: allow it on
private networks, or calls have no audio. Microphone and speaker are Windows' defaults (WASAPI).

Differences from macOS/Linux: `sipcall` is `bin\sipcall.cmd` + `bin\sipcall-core.ps1` (Windows
PowerShell), `--say` voices are Windows voices (`SIPCALL_VOICE="Microsoft Zira Desktop"`), and
`sipcall` gives baresip the Windows root certificates so the server's TLS certificate is checked.

## Usage

| Command | What it does |
|---|---|
| `sipcall` | Call the default contact with your microphone |
| `sipcall alice` | Call `sip:alice@sip.linphone.org` |
| `sipcall sip:bob@example.org` | Call any SIP address |
| `sipcall --listen` | Register and wait; type `/accept` to answer |
| `sipcall --say "text" [who]` | Speak `text` into the call instead of the microphone; the laptop's mic and speaker stay off |
| `sipcall --notify "text" [who]` | The same as `--say`, but in the background: returns at once and hangs up after 90 seconds (`SIPCALL_TIMEOUT`). Output goes to `sipcall-notify.log` in the temp folder |

Inside baresip: `/hangup` ends the call, `/quit` exits. When a call ends, baresip prints
packet counts and **lost** packets for each direction.

Environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `SIPCALL_USER` | required, e.g. `my-laptop` | The computer's account (also the account name in the Keychain, keyring or Credential Manager) |
| `SIPCALL_TARGET` | required unless you name who to call, e.g. `my-phone` | Who `sipcall` calls with no argument |
| `SIPCALL_VOICE` | system voice | Voice for `--say`. macOS: e.g. `"Samantha"`; Siri voices work only as the *system* voice (System Settings → Accessibility → Read & Speak). Linux: an espeak-ng voice, e.g. `en-us`. Windows: e.g. `"Microsoft Zira Desktop"` |
| `SIPCALL_PIPER_MODEL` | unset | Linux: a [piper](https://github.com/rhasspy/piper) voice model (`.onnx`) to use instead of espeak-ng, which sounds robotic. Needs `piper` on `PATH` |
| `SIPCALL_NAT` | `ice` | `ice`, `stun` or `none`: how baresip handles NAT and Linphone's relay |
| `SIPCALL_PTIME` | `20` | Audio packet size in ms |
| `SIPCALL_PLAYER` | sound card (`--say`, `--notify`: `none`) | Where the ringback and the call's audio play. `none` on a machine without a sound card (writes them to throwaway files; a failed ringback would end the call), or a baresip device such as `pulse,default` |
| `SIPCALL_TIMEOUT` | none (`--notify`: 90) | Quit baresip after this many seconds, for unattended calls |
| `SIPCALL_BARESIP` | `~/.local/opt/baresip` | Linux: where the patched baresip is installed (Windows: `%LOCALAPPDATA%\sipcall\baresip`) |
| `SIPCALL_TRACE` | off | `1` writes SIP messages and ICE details to `~/sipcall-trace.log` (it contains the call's SRTP keys — delete it afterwards) |

## Let your AI assistant call you

Add this to your assistant's instructions file (`CLAUDE.md` for Claude Code, `AGENTS.md` for
Codex and many others):

```markdown
When you are blocked waiting for my input, or you have finished a long task, phone me by
running `sipcall --notify "<short message>"` in the terminal.
```

Allow the command in the assistant's settings so it doesn't ask first; for Claude Code, in
`~/.claude/settings.json`:

```json
{ "permissions": { "allow": ["Bash(sipcall --notify:*)"] } }
```

## How it works

```
 You (baresip)  ──TLS SIP──▶  sip.linphone.org (Flexisip)  ◀──TLS SIP──  Phone (Linphone app)
       │                                                                        │
       └──── SRTP audio (Opus) ──▶  Linphone media relay 176.31.149.179  ◀──────┘
```

On macOS, `sipcall` runs Homebrew's `baresip` binary with `DYLD_LIBRARY_PATH` pointing at
`~/.local/lib/baresip-patched` (patched `libre` and `libbaresip`), and a module path
`~/.local/lib/baresip-modules` (Homebrew's modules plus a built `opus.so` and patched `ice.so`).
On Linux it runs the complete patched build in `~/.local/opt/baresip`, and on Windows the
static `baresip.exe` in `%LOCALAPPDATA%\sipcall\baresip`.
Per call it sets: TLS transport, mandatory SRTP, Opus mono with in-band FEC, ICE with rtcp-mux
against Google's STUN server, IPv4 only, and — with ICE — dials through baresip's local
control socket (`127.0.0.1` only) once registration succeeds.

For `--say`, macOS `say` (Linux: `espeak-ng` or `piper`; Windows: the built-in System.Speech)
renders the text, `afconvert` (Linux: `sox`; Windows: the speech engine itself) brings it to the
codec rate, and baresip's `aufile` module plays it as the call's audio source.

## The patches

All made against baresip/libre **4.12.0**; `scripts/build.sh` (Windows: `scripts\build.ps1`) applies them to fresh sources.

| Patch | Problem it fixes |
|---|---|
| `libre-0001-sip-allow-sips-routes` | Linphone adds a `sips:` Record-Route on TLS calls; libre refused it with *Function not implemented*, so the call dropped right after being answered |
| `libre-0002-ice-pass-media-before-validation` | libre threw away the phone's audio until an ICE pair was validated; SRTP already authenticates every packet |
| `baresip-0001-ice-fallback-relay-only-faster-checks` | ICE failure left the call silent; now falls back to the default (relay) address. Adds `ice_remote_relay_only` so only the phone's relay candidate is checked — its host/srflx candidates never answer here and, checked first and one at a time, made the relay check too late. Also fewer/more retransmits accordingly |
| `baresip-0002-stream-keep-ice-selected-address` | After ICE picked the relay, the phone's re-INVITE answer carried its unreachable srflx address and baresip switched the call's audio there, so the phone heard nothing |
| `baresip-0003-windows-getopt` | baresip's command-line parsing needs `getopt()`, which Windows' compiler doesn't have, so the Windows build failed; adds a small one, used on Windows only |

## What we found along the way

- **No password prompt:** baresip doesn't ask for one; it must be `auth_pass` in the account
  line (sipcall injects it from the Keychain, keyring or Credential Manager).
- **488 Not Acceptable:** the phone's Linphone requires encrypted audio → `mediaenc=srtp-mand`.
- **Only TLS reached the server** from the network it was tested on (plain TCP/UDP to 5060 get no reply).
- **Homebrew's baresip has only G.711** (telephone quality) → Opus module built separately.
- **macOS `say` WAVs** have extra chunks baresip's `aufile` rejects → rewritten with Python's `wave`.
- **`stun.linphone.org`** replies are rejected by baresip's NAT modules → Google STUN is used.
- **Choppy audio** was ~50% loss in both directions through Linphone's relay without ICE, regardless
  of packet size, network (Wi-Fi or mobile) or advertised address. Packet captures showed the Mac
  sends every packet and its own UDP path is clean. With ICE through the relay, loss drops to ~20%.

## Troubleshooting

- **Silence for several seconds at the start:** ICE checks run first (a few seconds). Wait.
- **`connectivity check failed`:** the relay check didn't get through; the patched module falls back
  to the relay address. Try again, or `SIPCALL_NAT=none sipcall ...` (always connects, choppier).
- **Two registrations (`[2 bindings]`)** means another client (e.g. the Linphone app or an old
  baresip) is signed in as the same user; quit it (`pkill baresip`; Windows: `taskkill /im baresip.exe`).
- **488 Not Acceptable on a fresh install:** baresip's default config has SRTP off; `sipcall`
  turns `srtp.so` on in its per-call copy, so this only matters if you run `baresip` directly.
- **Windows: `sipcall` closes at once or registration fails with a TLS error:** run it with
  `set SIPCALL_TRACE=1` and look at `%USERPROFILE%\sipcall-trace.log` (then delete it; it holds
  SRTP keys). A certificate error means Windows doesn't trust the root of sip.linphone.org's
  certificate (ISRG Root YR, Let's Encrypt): install pending Windows updates and try again.
- **After `brew upgrade baresip`** (macOS): the patched libraries must match the new version. Update
  `VERSION`, check the patches still apply, and rerun `scripts/build.sh && scripts/install.sh`.

## Layout

```
bin/sipcall             the launcher (macOS and Linux)
bin/sipcall.cmd         the launcher on Windows (runs bin/sipcall-core.ps1)
bin/sipcall-core.ps1    the Windows launcher's PowerShell part
patches/                source patches for libre and baresip 4.12.0
scripts/build.sh        download sources, patch, build into build/out
scripts/install.sh      install into ~/.local (build/out, or prebuilt/ on macOS)
scripts/build.ps1       Windows: download sources, patch, build into build\win\out
scripts/install.ps1     Windows: install into %LOCALAPPDATA%\sipcall
prebuilt/               macOS arm64 builds of the patched libre, libbaresip, opus.so, ice.so
```

## Security notes

- The password lives only in the Keychain (Linux: the keyring, or a mode-600 file; Windows:
  Credential Manager); `sipcall` writes it to a private temp file (mode 600; on Windows, your
  own temp folder) for the call's lifetime and deletes it on exit.
- `SIPCALL_TRACE` logs contain SRTP keys and digest responses — delete them after use.
- baresip's control socket is bound to `127.0.0.1` with a random port.
- Patch `libre-0002` accepts media before ICE validation; this relies on SRTP (mandatory here)
  for authenticity.
