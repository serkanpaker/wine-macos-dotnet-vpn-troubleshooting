# Wine on macOS: Fix `SocketException 0x2748`, Cloudflare WARP vs FortiClient VPN Conflicts, `Invalid session`, and `.NET 0xe0434352` Crashes

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: macOS](https://img.shields.io/badge/Platform-macOS-black.svg)](#environment)
[![Wine: Staging 11.x](https://img.shields.io/badge/Wine-Staging%2011.23-722F37.svg)](#environment)
[![Shell: Bash](https://img.shields.io/badge/Script-Bash-4EAA25.svg)](scripts/diagnose-wine-vpn.sh)

A concise, reproducible troubleshooting guide and read-only diagnostic script for running Windows **.NET Framework 4.x (WinForms/WPF)** enterprise desktop applications on **macOS** via **Wine Staging** without heavy virtual machines.

This repository documents three real-world failure modes that frequently appear together when using a corporate SSL VPN (**FortiClient**) alongside **Cloudflare WARP**:

1. `System.Net.Sockets.SocketException: Unknown error (0x2748)` (`HttpRequestException` / `WebException` / `HTTP 000`)
2. `System.Security.SecurityException: Invalid session` after the VPN disconnects and reconnects
3. Unhandled `.NET` exceptions (`0xe0434352`) in Wine Staging (`HRESULT 0x80131534` `TypeInitializationException` and `HRESULT 0x80131502` invalid argument)

---

## Quick Diagnosis Table

| Symptom / Error Code | Root Cause | Fix |
| :--- | :--- | :--- |
| `SocketException: Unknown error (0x2748)` and `curl` returns `HTTP 000` | Corporate VPN (`FortiClient`) is `Disconnected` while **Cloudflare WARP** (`utun*`, `172.16.0.2`, `2606:4700::`) captures traffic to the internal host | Turn off Cloudflare WARP, reconnect FortiClient VPN, and verify `HTTP 200` |
| `System.Security.SecurityException: Invalid session` even after `HTTP 200` returns | Server-side session token was invalidated when the VPN dropped or switched tunnels | Fully quit the Wine application and restart it to sign in with a fresh session |
| Child process crash: `0xe0434352` with `HRESULT 0x80131534` | Unhandled .NET `TypeInitializationException` (`COR_E_TYPEINITIALIZATION`) in a spawned helper process after network/session disruption | Restore network path first, kill lingering Wine client processes, and relaunch cleanly |
| Win32 helper crash: `0xe0434352` with `HRESULT 0x80131502` | Empty or invalid `HWND` argument parsed without validation in a C# Win32 bridge tool | Validate arguments before `Convert.ToInt64`, wrap `Main` in `try/catch`, return exit code `1` |
| Automated clicks appear ignored, then open multiple dialogs later | `PostMessageW(BM_CLICK)` queued behind a synchronous server call or modal error dialog | Check for blocking dialogs/server calls before retrying clicks |

---

## Environment

- **Host OS:** macOS (`Darwin 27.2.0`)
- **Compatibility Layer:** `Wine Staging 11.23` (`x86_64`, guest: `i386` / `wow64`), Windows version set to `Windows 10`
- **Client Runtime:** .NET Framework 4.x desktop client (WinForms + embedded WPF child processes, HTTPS Web API client using `HttpClientHandler` and `Polly` retries)
- **VPN / Tunnel Software:** FortiClient macOS VPN (`com.fortinet.forticlient.macos.vpn`) and Cloudflare WARP (`com.cloudflare.1dot1dot1dot1.macos`)

---

## Problem 1: `SocketException (0x2748)` Caused by Cloudflare WARP vs FortiClient Conflict

When calling an internal HTTPS endpoint from the .NET client inside Wine, requests fail with:

```text
System.Net.Http.HttpRequestException: An error occurred while sending the request.
 ---> System.Net.WebException: Unable to connect to the remote server
 ---> System.Net.Sockets.SocketException: Unknown error (0x2748)
   at System.Net.Sockets.Socket.BeginConnectEx(...)
   at System.Net.ServicePoint.ConnectSocketInternal(...)
```

On Windows, `0x2748` (`10056`) is `WSAEISCONN`. Under Wine (`ws2_32.so`) on macOS, this often misleads developers into blaming Wine's socket layer or TLS stack, even when the real problem is macOS host routing.

### How to Confirm the Root Cause

Run the bundled read-only diagnostic script:

```bash
chmod +x scripts/diagnose-wine-vpn.sh
./scripts/diagnose-wine-vpn.sh app.internal.example
```

Or run the checks manually:

```bash
# 1. Confirm HTTPS reachability outside Wine
curl -sS -o /dev/null -w "HTTP %{http_code} (%{time_total}s)\n" --max-time 6 "https://app.internal.example/"

# 2. Check macOS VPN connection state
scutil --nc list

# 3. Check which network interface carries traffic to the target host
route -n get app.internal.example

# 4. Inspect the tunnel interface returned above (example: utun4)
ifconfig utun4

# 5. Check running VPN / WARP daemons
pgrep -fl "Forti|WARP|Cloudflare"
```

### Observed Conflicting State

```text
HTTP 000 (6.003290s)
* (Disconnected)  <uuid>  VPN (com.fortinet.forticlient.macos.vpn) "VPN"

route to: 198.51.100.10
  interface: utun4

utun4: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1300
    inet 172.16.0.2 --> 172.16.0.2 netmask 0xffffffff
    inet6 2606:4700:110:... prefixlen 128
```

The `172.16.0.2` IPv4 address and `2606:4700::` IPv6 prefix belong to **Cloudflare WARP**, not FortiClient. Because FortiClient was `Disconnected`, traffic to the internal server (`198.51.100.10`, RFC 5737 placeholder) was routed into WARP's tunnel and timed out.

### Fix

1. Disable **Cloudflare WARP** before connecting to the corporate network.
2. Reconnect **FortiClient VPN**.
3. Verify connectivity returns `HTTP 200` (sub-second latency):
   ```bash
   ./scripts/diagnose-wine-vpn.sh app.internal.example
   ```

---

## Problem 2: `System.Security.SecurityException: Invalid session` After VPN Reconnect

Even after FortiClient reconnects and `curl` returns `HTTP 200`, repeating the same action inside the already-open Wine app throws:

```text
System.Security.SecurityException: Invalid session
   at Enterprise.WebApi.Proxies.ProxyBase.CheckStatusCodeAndThrow(...)
The Zone of the assembly that failed was:
MyComputer
```

### Why This Happens

Stateful desktop clients keep an in-memory authentication/session token. When the VPN drops or changes source tunnel/IP, the server invalidates that session. Reconnecting the VPN restores transport connectivity, not the expired session token.

### Fix

1. Copy or note any unsaved UI filters or form inputs.
2. Fully close the Windows/.NET application (and verify no orphaned client processes remain).
3. Relaunch through Wine and sign in again to obtain a valid session.

---

## Problem 3: Unhandled Exception `0xe0434352` (`HRESULT 0x80131534`) in Wine Staging

`0xe0434352` is the Windows SEH exception code for **any** unhandled .NET CLR exception (`"ECC"` in ASCII). Always inspect the **HRESULT** on the stack dump to identify the real exception instead of assuming a Wine bug:

| HRESULT | .NET Exception | Common Cause |
| :--- | :--- | :--- |
| `0xffffffff80131534` | `TypeInitializationException` (`COR_E_TYPEINITIALIZATION`) | Static constructor failed (for example, child viewer/editor launched during a broken network/session state) |
| `0xffffffff80131502` | `ArgumentOutOfRangeException` / invalid argument | Missing CLI argument validation in a custom C# helper (such as parsing an empty `HWND` string) |

Full sanitized crash excerpts are archived in [docs/sanitized-error-signatures.md](docs/sanitized-error-signatures.md).

### Preventing Helper Crashes in In-Prefix Win32 Automation

On macOS, Wine's `winemac.drv` exposes only top-level window frames to macOS Accessibility (`AX`), so automation scripts often run a small C# Win32 bridge (`EnumWindows`, `BM_CLICK`, `WM_GETTEXT`, `WM_SETTEXT`) inside the same `WINEPREFIX`.

Two practical lessons from debugging it:

1. **Always validate `HWND` arguments and wrap `Main` in `try/catch`:** An uncaught `FormatException` or `ArgumentException` pops up the blocking Wine crash dialog (`0xe0434352`).
   ```csharp
   static IntPtr ParseHwnd(string s) {
       if (string.IsNullOrWhiteSpace(s))
           throw new ArgumentException("Empty HWND argument.");
       string clean = s.Trim();
       if (clean.StartsWith("0x", StringComparison.OrdinalIgnoreCase))
           clean = clean.Substring(2);
       return new IntPtr(Convert.ToInt64(clean, 16));
   }
   ```
2. **Expect queued `PostMessageW(BM_CLICK)` events during synchronous network timeouts:** If a button click triggers a hanging server request, repeated `BM_CLICK` calls queue up and fire all at once after the timeout dialog appears. Check for blocking modal dialogs before sending another click.

---

## FAQ

### Why does Wine show `SocketException: Unknown error (0x2748)` on macOS?
`0x2748` maps to `WSAEISCONN`. On macOS Wine Staging, `HttpClient` / `BeginConnectEx` retries can surface it when the target host is unreachable because a VPN disconnected or another tunnel interface (like Cloudflare WARP) captured the route. Test with `curl` on macOS first to separate host routing from Wine issues.

### Why do Cloudflare WARP and FortiClient VPN conflict on macOS?
Both use `utun` interfaces. When FortiClient is disconnected (or drops mid-session), WARP stays active on an interface such as `utun4` (`172.16.0.2`, `2606:4700::`) and swallows routes destined for private/corporate endpoints, producing `HTTP 000` timeouts.

### Does restarting the VPN fix `System.Security.SecurityException: Invalid session`?
No. Reconnecting the VPN only fixes network reachability (`HTTP 200`). You must fully exit the desktop client and sign in again to create a new authenticated session.

### Is `Unhandled exception: 0xe0434352` a Wine bug?
Not necessarily. `0xe0434352` is the generic .NET CLR exception code. Inspect the stack dump HRESULT (for example, `0x80131534` for `TypeInitializationException` or `0x80131502` for argument errors) to find the actual managed exception.

---

## Related Keywords

`wine macos` · `wine staging 11` · `dotnet wine macos` · `SocketException 0x2748` · `WSAEISCONN` · `HttpRequestException` · `Unable to connect to the remote server` · `Cloudflare WARP FortiClient conflict` · `macOS utun4 routing` · `Invalid session SecurityException` · `0xe0434352` · `0x80131534` · `TypeInitializationException` · `winemac.drv` · `WinForms automation` · `wow64`

## License

MIT License. See [LICENSE](LICENSE).
