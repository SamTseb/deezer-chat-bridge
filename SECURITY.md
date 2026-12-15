# Security

CDP can access application state and execute JavaScript inside the browser renderer. It is not an authenticated service or security sandbox.

- Keep port 9222 bound to 127.0.0.1. Never expose it to a LAN, tunnel or public network. Local processes can still access CDP.
- Enable debugging and unpacked extensions only on devices where permitted.
- Review downloaded scripts. Do not bypass execution policy or browser confirmations.
- The extension is scoped to ChatGPT and Deezer, validates URL and payload, and requires an explicit user click. It has no background network service.
- The URL handler accepts bounded base64url JSON and invokes a fixed script with decoded metadata as arguments, not executable code. A registered handler is callable by other local applications or browser origins subject to OS/browser approval; it is not an authorization boundary.
- The launcher uses UI controls and media metadata; it does not request cookies, passwords, private API credentials or music files.
- Logs include track metadata and stay local. Do not publish logs or authentication material.
- Close debug-enabled Deezer when not using it.

Report security problems privately to the repository owner when possible.
