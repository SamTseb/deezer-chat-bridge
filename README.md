# Deezer Chat Bridge

Play music recommendations directly in Deezer Desktop on Windows without manually searching for tracks or switching applications.

[![CI](https://github.com/SamTseb/deezer-chat-bridge/actions/workflows/ci.yml/badge.svg)](https://github.com/SamTseb/deezer-chat-bridge/actions/workflows/ci.yml)

Independent, unofficial integration. Not affiliated with Deezer or OpenAI.

## Features

- One-click playback from specially marked ChatGPT links in Microsoft Edge.
- Exact artist and title matching through Deezer's existing UI, with playback verification.
- Per-user Windows URL handler, hidden PowerShell invocation and a dedicated Deezer CDP shortcut.
- No administrator privileges, execution-policy overrides, private Deezer API or external runtime dependencies.

## Architecture

```mermaid
flowchart LR
    A["ChatGPT HTTPS link"] --> B["Edge extension"]
    B --> C["deezer-chat-play URL handler"]
    C --> D["PowerShell launcher"]
    D -->|CDP on 127.0.0.1:9222| E["Deezer Desktop"]
    E --> F["Search, play, verify"]
```

## Requirements

Windows PowerShell 5.1, native Deezer Desktop installed at the standard per-user path, Microsoft Edge with permission to load an unpacked extension, and a signed-in Deezer account with access to the requested music.

Original launcher and extension tested manually with Deezer Desktop 8.0.10 on Windows and Edge. The consolidated installer is a new packaging change; other versions and browsers are not certified.

## Install

1. Download or clone this repository into a persistent local directory.
2. Review the scripts. In Windows PowerShell 5.1, from the repository directory, run:

   ```powershell
   .\scripts\Install.ps1
   ```

   If Windows flags downloaded scripts, review their contents and use Unblock-File only on specific trusted scripts if permitted. Do not change global execution policy.
3. Disable Deezer's built-in autostart if desired. Fully close Deezer (including its tray process), then launch the new **Deezer CDP** desktop shortcut.
4. Open `edge://extensions/`, enable Developer mode if permitted, select **Load unpacked**, and choose the repository's `extension` directory.
5. Reload ChatGPT. Click a marked link and approve the browser's external app prompt if shown.

Already using the original prototype? It shares the same protocol and install directory. The installer intentionally refuses to overwrite an existing registration or folder. Keep your working installation, or uninstall the old protocol and back up/rename its retained folder before installing the new package. No migration of links is required.

## Usage

Try this link from ChatGPT after installation:

[Bring Me To Life — Evanescence](https://www.deezer.com/track/80274512#deezer-chat-play=eyJhcnRpc3QiOiJFdmFuZXNjZW5jZSIsInRpdGxlIjoiQnJpbmcgTWUgVG8gTGlmZSJ9)

Only trusted ordinary clicks on specially marked HTTPS track links are intercepted on ChatGPT. Regular links remain normal Deezer links. If a Deezer tab opens, use the explicit **Play in Deezer Desktop** fallback button if it appears. GitHub itself is not an intercepted origin.

Direct invocation:

```powershell
.\scripts\Deezer-Launcher.ps1 -Artist "Rammstein" -Title "Sonne"
```

See [link format](docs/link-format.md) for generating compatible links.

## Troubleshooting

- Ensure Deezer is running via the CDP shortcut; check `http://127.0.0.1:9222/json/version` locally.
- If a webpage opens instead, use ordinary Markdown links in ChatGPT, not custom interactive buttons.
- Inspect the local log:

  ```powershell
  Get-Content "$env:LOCALAPPDATA\DeezerChatPlay\last-result.txt"
  ```

- If the exact top result cannot be found, playback is not attempted. The track may be unavailable, or Deezer's UI may have changed.
- Never share cookies, tokens or unredacted debugging logs.

## Limitations

- Deezer must be started manually using the dedicated shortcut. No Windows autostart is installed.
- Numeric track IDs are included for link compatibility, but playback is selected and verified by title and artist. Different releases with identical metadata may not be distinguishable.
- English UI labels and current DOM selectors are required. UI changes may break the integration.
- Windows PowerShell may briefly flash despite hidden window mode.
- Other AI assistants and browsers are not implemented or certified.
- CDP grants powerful local application access. Bind it to loopback only; close Deezer when not using the integration. See [SECURITY.md](SECURITY.md).

## Development

Run `node --test tests/bridge.test.js` with Node.js 22+. CI checks JavaScript, PowerShell syntax and packages the extension and scripts. These are static/fixture-based checks, not a live Deezer integration test.

## Uninstall

Run `.\scripts\Uninstall.ps1` from Windows PowerShell, remove the extension in Edge and restart Deezer normally. The script removes the owned protocol and matching desktop shortcut, retaining installed scripts and logs for review. Delete the retained folder manually if no longer needed.

## License

MIT. See [LICENSE](LICENSE).
