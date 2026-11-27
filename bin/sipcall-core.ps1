# sipcall for Windows: call over a sip.linphone.org account with the patched baresip from
# scripts\build.ps1 (see README.md). Same commands and SIPCALL_* variables as bin/sipcall.
# Run it through sipcall.cmd, which starts Windows PowerShell (needed for System.Speech).
#
#   sipcall                 call the default contact
#   sipcall <user|sip-uri>  call someone else, e.g. sipcall alice  or  sipcall sip:bob@example.org
#   sipcall --listen        just register and wait for incoming calls
#   sipcall --say "text" [user|sip-uri]
#                           speak "text" into the call instead of the microphone, with Windows'
#                           own speech (voice: SIPCALL_VOICE="Microsoft Zira Desktop")
#   sipcall --notify "text" [user|sip-uri]
#                           the same as --say, but in the background: returns at once, for
#                           scripts and AI assistants; hangs up after SIPCALL_TIMEOUT (90) seconds
#
# Accounts (open a new terminal after setting them):
#   setx SIPCALL_USER <computer's account>
#   setx SIPCALL_TARGET <phone's account>
#
# Password store, Windows Credential Manager (it asks for the password):
#   cmdkey /generic:linphone-sip /user:<your-sip-user> /pass
$ErrorActionPreference = 'Stop'

$SipUser = $env:SIPCALL_USER
$SipDomain = 'sip.linphone.org'
$DefaultTarget = $env:SIPCALL_TARGET
$BaseConf = Join-Path $env:USERPROFILE '.baresip'
$Prefix = if ($env:SIPCALL_BARESIP) { $env:SIPCALL_BARESIP } else { Join-Path $env:LOCALAPPDATA 'sipcall\baresip' }
$Baresip = Join-Path $Prefix 'baresip.exe'

function Fail([string]$msg) { [Console]::Error.WriteLine("sipcall: $msg"); exit 1 }

# The background half of --notify (below) passes the text in SIPCALL_NOTIFY_TEXT, out of reach
# of cmd.exe's quoting rules.
$argv = @($args)
if ($argv.Count -gt 0 -and $argv[0] -eq '--notify-run') {
	$argv = @('--say', $env:SIPCALL_NOTIFY_TEXT) + @($argv | Select-Object -Skip 1)
}

# Who is called: the argument after --say/--notify's text, or the first one; else SIPCALL_TARGET.
# (--notify-run is the background half of --notify; its text comes from the environment.)
$who = if ($argv.Count -gt 0 -and $argv[0] -in '--say', '--notify') { $argv[2] } else { $argv[0] }
if (-not $SipUser -or (-not $who -and -not $DefaultTarget)) {
	Fail "set the account to call from and the default contact, then open a new terminal:`n  setx SIPCALL_USER <computer's account>`n  setx SIPCALL_TARGET <phone's account>"
}

if (-not (Test-Path $Baresip)) {
	Fail "patched baresip not found in $Prefix (run scripts\build.ps1 and scripts\install.ps1)"
}

Add-Type -Namespace SipCall -Name Cred -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct CREDENTIAL {
	public int Flags; public int Type; public string TargetName; public string Comment;
	public long LastWritten; public int CredentialBlobSize; public IntPtr CredentialBlob;
	public int Persist; public int AttributeCount; public IntPtr Attributes;
	public string TargetAlias; public string UserName;
}
[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool CredRead(string target, int type, int flags, out IntPtr cred);
[DllImport("advapi32.dll")]
public static extern void CredFree(IntPtr cred);
'@

$pass = $null
$credPtr = [IntPtr]::Zero
if ([SipCall.Cred]::CredRead('linphone-sip', 1, 0, [ref]$credPtr)) { # 1 = CRED_TYPE_GENERIC
	try {
		$cred = [Runtime.InteropServices.Marshal]::PtrToStructure($credPtr, [type][SipCall.Cred+CREDENTIAL])
		if ($cred.UserName -eq $SipUser -and $cred.CredentialBlobSize -gt 0) {
			$pass = [Runtime.InteropServices.Marshal]::PtrToStringUni($cred.CredentialBlob, [int]($cred.CredentialBlobSize / 2))
		}
	} finally {
		[SipCall.Cred]::CredFree($credPtr)
	}
}
if (-not $pass) {
	Fail "no password for $SipUser in Credential Manager. Store it once with:`n  cmdkey /generic:linphone-sip /user:$SipUser /pass"
}

# --notify: run this script again with --say in the background and return at once.
if ($argv.Count -gt 0 -and $argv[0] -eq '--notify') {
	if ($argv.Count -lt 2 -or -not $argv[1]) { Fail '--notify needs the text to speak' }
	$timeout = if ($env:SIPCALL_TIMEOUT) { [int]$env:SIPCALL_TIMEOUT } else { 90 }
	$log = Join-Path ([IO.Path]::GetTempPath()) 'sipcall-notify.log'
	# The background call inherits these. cmd.exe does the log redirection, so baresip writes to
	# the file itself instead of through PowerShell, and its console input stays open.
	$env:SIPCALL_TIMEOUT = "$timeout"
	$env:SIPCALL_NOTIFY_TEXT = $argv[1]
	$who = @($argv | Select-Object -Skip 2 | ForEach-Object { '"' + ($_ -replace '"', '') + '"' }) -join ' '
	$line = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" --notify-run $who > `"$log`" 2>&1"
	$call = Start-Process cmd.exe -ArgumentList "/d /c `"$line`"" -WindowStyle Hidden -PassThru
	# baresip's own timeout stops it gracefully, which can hang for good when the phone has
	# already dropped the connection. Then stop this call's baresip outright
	# (cmd.exe -> powershell.exe -> baresip.exe); the --say run still deletes its temp config.
	$watch = @"
Start-Sleep -Seconds $($timeout + 15)
Get-CimInstance Win32_Process -Filter 'ParentProcessId=$($call.Id)' | ForEach-Object {
	Get-CimInstance Win32_Process -Filter "ParentProcessId=`$(`$_.ProcessId) AND Name='baresip.exe'" |
		Invoke-CimMethod -MethodName Terminate | Out-Null
}
"@
	$enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($watch))
	Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc" -WindowStyle Hidden
	Write-Host "sipcall: calling in the background (log: $log)"
	exit 0
}

# Throwaway config dir so the password never sits in a file after the call. baresip runs inside
# it, and files in it are named relatively: its config parser stops at spaces, which Windows
# user folders often have.
$conf = Join-Path ([IO.Path]::GetTempPath()) ("sipcall-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $conf | Out-Null
$dialer = $null
Push-Location $conf
try {
	foreach ($f in 'config', 'contacts', 'uuid') {
		$p = Join-Path $BaseConf $f
		if (Test-Path $p) { Copy-Item $p $conf }
	}
	$configFile = Join-Path $conf 'config'
	if (-not (Test-Path $configFile)) { Fail "$BaseConf\config is missing (run scripts\install.ps1)" }
	$utf8 = New-Object Text.UTF8Encoding $false
	$cfg = [IO.File]::ReadAllText($configFile)
	# Regex replace on whole lines; module names end in .dll here (.so on macOS and Linux).
	function Set-Conf([string]$pattern, [string]$replacement) {
		$script:cfg = [regex]::Replace($script:cfg, "(?m)$pattern", $replacement)
	}
	function Enable-Module([string]$name, [string]$kind = 'module') {
		Set-Conf "^#$kind([ \t]*)$name\.(so|dll)" "$kind`$1$name.`$2"
	}

	# Without ICE, Linphone's media relay drops about every other packet in both directions,
	# whatever address the SDP carries. With ICE and rtcp-mux, as the Linphone apps use, the call
	# settles on the relay's ICE ports and loses far less. SIPCALL_NAT picks how baresip
	# advertises itself:
	#   ice   ICE candidates with rtcp-mux (default)
	#   stun  public address from a STUN lookup
	#   none  private address
	# baresip's NAT modules reject stun.linphone.org's replies, so Google's STUN server is used.
	$stun = 'stunserver=stun:stun.l.google.com:19302'
	switch ($(if ($env:SIPCALL_NAT) { $env:SIPCALL_NAT } else { 'ice' })) {
		'none' { $nat = '' }
		'stun' { $nat = ";medianat=stun;$stun" }
		'ice'  { $nat = ";medianat=ice;$stun;rtcp_mux=yes" }
		default { Fail 'SIPCALL_NAT must be none, stun or ice' }
	}
	$ptime = if ($env:SIPCALL_PTIME) { $env:SIPCALL_PTIME } else { '20' }
	[IO.File]::WriteAllText((Join-Path $conf 'accounts'),
		"<sip:$SipUser@$SipDomain;transport=tls>;auth_pass=$pass;regint=600;mediaenc=srtp-mand;ptime=$ptime$nat`n", $utf8)
	$pass = $null
	# The phone's host and srflx candidates are never reachable from here, and checking them first
	# made the relay check too late, so ICE (patched module) pairs with relay candidates only.
	if ($nat -like '*ice*') { $cfg += "`nice_remote_relay_only`tyes`n" }

	# Opus is compiled into this static build (scripts\build.ps1 checks). Opus first, so HD audio
	# is used whenever the other side supports it; G.711 stays as fallback. Mono voice profile
	# with in-band FEC, so a lost packet is rebuilt instead of heard as a gap.
	Enable-Module 'opus'
	Set-Conf '^#*opus_stereo[^\r\n]*' "opus_stereo`t`tno"
	Set-Conf '^#*opus_sprop_stereo[^\r\n]*' "opus_sprop_stereo`tno"
	Set-Conf '^#*opus_inbandfec[^\r\n]*' "opus_inbandfec`t`tyes"
	Set-Conf '^#*opus_packet_loss[^\r\n]*' "opus_packet_loss`t15"
	Set-Conf '^#*opus_application[^\r\n]*' "opus_application`tvoip"
	Set-Conf '^opus_bitrate[^\r\n]*' "opus_bitrate`t`t32000"
	$speechRate = 48000

	# Linphone rejects unencrypted calls (488), and baresip's default config leaves SRTP off.
	Enable-Module 'srtp'
	# Print packet loss and jitter when the call ends, to tell network trouble from local trouble.
	Set-Conf '^rtp_stats[^\r\n]*' "rtp_stats`t`tyes"
	$cfg += "`nmodule`t`t`trtcpsummary.dll`n"

	# Windows has no /etc/ssl, so baresip's default config leaves TLS unverified. Hand it the
	# Windows root certificates instead, so the server's certificate is checked as on macOS/Linux.
	# Windows only downloads a root when it first needs one, and sip.linphone.org chains to a new
	# Let's Encrypt root (ISRG Root YR), so validate the server once with Windows' own TLS and add
	# the root it trusts.
	$script:serverRoot = $null
	$tcp = New-Object Net.Sockets.TcpClient
	try {
		if ($tcp.ConnectAsync($SipDomain, 5061).Wait(5000)) {
			$ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, {
				param($s, $cert, $chain, $errors)
				if ($errors -eq 'None') {
					$script:serverRoot = $chain.ChainElements[$chain.ChainElements.Count - 1].Certificate.RawData
				}
				$true
			})
			$ssl.AuthenticateAsClient($SipDomain)
			$ssl.Dispose()
		}
	} catch {
		# no network or no TLS here; baresip will report it
	} finally {
		$tcp.Close()
	}
	$roots = @(Get-ChildItem Cert:\LocalMachine\Root, Cert:\CurrentUser\Root | ForEach-Object { , $_.RawData })
	if ($script:serverRoot) { $roots += , $script:serverRoot }
	$pem = foreach ($der in $roots) {
		"-----BEGIN CERTIFICATE-----`n" + [Convert]::ToBase64String($der, 'InsertLineBreaks') +
			"`n-----END CERTIFICATE-----`n"
	}
	[IO.File]::WriteAllText((Join-Path $conf 'ca.pem'), ($pem -join ''), $utf8)
	Set-Conf '^#?sip_cafile[^\r\n]*' "sip_cafile`t`tca.pem"
	Set-Conf '^sip_capath' '#sip_capath'

	# Machines without a sound card can't play the ringback tone or the call, and a failed
	# ringback ends the call. SIPCALL_PLAYER=none writes both to files in the throwaway config dir
	# instead; any other value is a baresip device, e.g. "wasapi,<device name>".
	# --say uses neither microphone nor speaker, so it defaults to none.
	$player = $env:SIPCALL_PLAYER
	if (-not $player -and $argv.Count -gt 0 -and $argv[0] -eq '--say') { $player = 'none' }
	$alert = $player
	if ($player -eq 'none') { $player = 'aufile,heard.wav'; $alert = 'aufile,alert.wav' }
	if ($player) {
		if ($player -like 'aufile*') { Enable-Module 'aufile' }
		Set-Conf '^audio_player[^\r\n]*' ("audio_player`t`t" + $player.Replace('$', '$$'))
		Set-Conf '^audio_alert[^\r\n]*' ("audio_alert`t`t" + $alert.Replace('$', '$$'))
	}

	$rest = $argv
	if ($rest.Count -gt 0 -and $rest[0] -eq '--say') {
		if ($rest.Count -lt 2 -or -not $rest[1]) { Fail '--say needs the text to speak' }
		# 1s pause so the callee has the phone at their ear; the file only starts playing once
		# media flows (after ICE), so a short pause is enough. Windows' speech writes the codec's
		# rate directly.
		Add-Type -AssemblyName System.Speech
		$synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
		try {
			if ($env:SIPCALL_VOICE) {
				$installed = $synth.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name }
				if ($installed -contains $env:SIPCALL_VOICE) {
					$synth.SelectVoice($env:SIPCALL_VOICE)
				} else {
					[Console]::Error.WriteLine("sipcall: voice '$($env:SIPCALL_VOICE)' is not installed; using the default voice. Installed: $($installed -join ', ')")
				}
			}
			$format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo($speechRate,
				[System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen, [System.Speech.AudioFormat.AudioChannel]::Mono)
			$synth.SetOutputToWaveFile((Join-Path $conf 'raw.wav'), $format)
			$prompt = New-Object System.Speech.Synthesis.PromptBuilder
			$prompt.AppendBreak([TimeSpan]::FromSeconds(1))
			$prompt.AppendText($rest[1])
			$synth.Speak($prompt)
		} finally {
			$synth.Dispose()
		}

		# Rewrite the WAV with only a plain fmt and data chunk, which is what baresip's aufile
		# reads most reliably (as the Python rewrite does on macOS and Linux).
		$b = [IO.File]::ReadAllBytes((Join-Path $conf 'raw.wav'))
		$pos = 12; $fmtAt = -1; $dataAt = -1; $dataLen = 0
		while ($pos + 8 -le $b.Length) {
			$id = [Text.Encoding]::ASCII.GetString($b, $pos, 4)
			$size = [BitConverter]::ToInt32($b, $pos + 4)
			if ($id -eq 'fmt ') { $fmtAt = $pos + 8 }
			if ($id -eq 'data') { $dataAt = $pos + 8; $dataLen = [Math]::Min($size, $b.Length - $dataAt); break }
			$pos += 8 + $size + ($size % 2)
		}
		if ($fmtAt -lt 0 -or $dataAt -lt 0) { Fail 'speech output is not a usable WAV file' }
		$w = New-Object IO.BinaryWriter([IO.File]::Create((Join-Path $conf 'say.wav')))
		try {
			$w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([int](36 + $dataLen))
			$w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt ')); $w.Write([int]16)
			$w.Write($b, $fmtAt, 16)
			$w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([int]$dataLen)
			$w.Write($b, $dataAt, $dataLen)
		} finally {
			$w.Close()
		}

		Enable-Module 'aufile'
		Set-Conf '^audio_source[^\r\n]*' "audio_source`t`taufile,say.wav"
		Write-Host 'sipcall: the call will hear your text instead of the microphone'
		$rest = @($rest | Select-Object -Skip 2)
	}

	$target = if ($rest.Count -gt 0) { $rest[0] } else { $DefaultTarget }
	$baresipArgs = @('-f', $conf)
	if ($nat) { $baresipArgs += '-4' }
	# Quit after this many seconds, for unattended calls.
	if ($env:SIPCALL_TIMEOUT) { $baresipArgs += @('-t', $env:SIPCALL_TIMEOUT) }
	if ($target -ne '--listen') {
		if ($target -notlike 'sip:*') { $target = "sip:$target@$SipDomain" }
		Write-Host "sipcall: will dial $target  (/hangup to end, /quit to exit)"
		if (-not $nat) {
			$baresipArgs += @('-e', "/dial $target")
		} else {
			# With STUN or ICE, a call dialled before registration has no local address yet and
			# fails, so dial over baresip's local control socket once registration succeeds.
			$ctrlPort = Get-Random -Minimum 20000 -Maximum 40000
			Enable-Module 'ctrl_tcp' 'module_app'
			Set-Conf '^ctrl_tcp_listen[^\r\n]*' "ctrl_tcp_listen`t`t127.0.0.1:$ctrlPort"
			$dialer = [PowerShell]::Create().AddScript({
				param($port, $target)
				$deadline = (Get-Date).AddSeconds(20)
				while ($true) {
					try { $client = New-Object Net.Sockets.TcpClient('127.0.0.1', $port); break }
					catch { if ((Get-Date) -gt $deadline) { return }; Start-Sleep -Milliseconds 200 }
				}
				$stream = $client.GetStream()
				$stream.ReadTimeout = 5000
				$seen = ''
				$chunk = New-Object byte[] 4096
				try {
					while ($seen -notmatch 'REGISTER_OK') {
						$n = $stream.Read($chunk, 0, $chunk.Length)
						if ($n -le 0) { return }
						$seen += [Text.Encoding]::UTF8.GetString($chunk, 0, $n)
					}
				} catch {
					# registered before we connected; dial anyway
				}
				$msg = [Text.Encoding]::UTF8.GetBytes((@{ command = 'dial'; params = $target; token = 'sipcall' } | ConvertTo-Json -Compress))
				$frame = [byte[]]([Text.Encoding]::ASCII.GetBytes("$($msg.Length):") + $msg + [Text.Encoding]::ASCII.GetBytes(','))
				$stream.Write($frame, 0, $frame.Length)
				Start-Sleep -Seconds 1
				$client.Close()
			}).AddArgument($ctrlPort).AddArgument($target)
		}
	}

	[IO.File]::WriteAllText($configFile, $cfg, $utf8)
	if ($dialer) { $null = $dialer.BeginInvoke() }

	if ($env:SIPCALL_TRACE -eq '1') {
		# SIP messages go to %USERPROFILE%\sipcall-trace.log. It holds the call's SRTP keys:
		# delete it afterwards. -v adds the ICE module's per-candidate-pair dump.
		$trace = Join-Path $env:USERPROFILE 'sipcall-trace.log'
		Write-Host "sipcall: tracing SIP messages to $trace"
		$ErrorActionPreference = 'Continue'
		& $Baresip -s -v @baresipArgs 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $trace
	} else {
		& $Baresip @baresipArgs
	}
} finally {
	if ($dialer) { $dialer.Dispose() }
	Pop-Location
	Remove-Item -Recurse -Force $conf -ErrorAction SilentlyContinue
}
