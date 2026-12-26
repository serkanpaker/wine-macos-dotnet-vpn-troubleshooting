# Sanitized Error Signatures

All hostnames, internal assembly namespaces, user names, and paths have been replaced with generic placeholders.

## 1. SocketException `0x2748` (`HttpRequestException`) During VPN / WARP Conflict

```text
System.Net.Http.HttpRequestException: An error occurred while sending the request.
 ---> System.Net.WebException: Unable to connect to the remote server
 ---> System.Net.Sockets.SocketException: Unknown error (0x2748)
   at System.Net.Sockets.Socket.BeginConnectEx(EndPoint remoteEP, Boolean flowContext, AsyncCallback callback, Object state)
   at System.Net.Sockets.Socket.UnsafeBeginConnect(EndPoint remoteEP, AsyncCallback callback, Object state)
   at System.Net.ServicePoint.ConnectSocketInternal(Boolean connectFailure, Socket s4, Socket s6, Socket& socket, IPAddress& address, ConnectSocketState state, IAsyncResult asyncResult, Exception& exception)
   --- End of inner exception stack trace ---
   at System.Net.HttpWebRequest.EndGetRequestStream(IAsyncResult asyncResult, TransportContext& context)
   at System.Net.Http.HttpClientHandler.GetRequestStreamCallback(IAsyncResult ar)
   --- End of inner exception stack trace ---
   at Enterprise.WebApi.Proxies.Resilience.HttpClientExtensions.ExecuteWithContextAsync(...)
   at Polly.ResiliencePipeline.ExecuteAsync(...)
   at Enterprise.WebApi.Proxies.ProxyBase.ReturnResponseBodyStreamAsync(...)
   at Enterprise.Client.WorklistService.CreateSearchQuery(...)
```

Note: In Winsock, `0x2748` (`10056`) maps to `WSAEISCONN` ("A connect request was made on an already-connected socket"). Under Wine's `ws2_32.so` on macOS, it can surface on async `BeginConnectEx` retry loops when the underlying route or `utun` tunnel is broken or intercepted.

## 2. `System.Security.SecurityException: Invalid session` After Network Drop

```text
System.Security.SecurityException: Invalid session
   at Enterprise.WebApi.Proxies.ProxyBase.CheckStatusCodeAndThrow(...)
   at Enterprise.WebApi.Proxies.ProxyBase.ReturnResponseBodyStreamAsync(...)
   at Enterprise.Client.WorklistService.CreateSearchQuery(...)
The Zone of the assembly that failed was:
MyComputer
```

## 3. Child Process Crash (`0xe0434352`, `HRESULT 0x80131534`) Under Wine Staging

```text
Unhandled exception: 0xe0434352 in 64-bit code (0x006f342972590d).
Stack dump hint:
  HRESULT: 0xffffffff80131534   (COR_E_TYPEINITIALIZATION / System.TypeInitializationException)
Backtrace:
  =>0 0x006f342972590d in kernelbase (+0x1590d)
    1 0x006f3426d1a451 in clr (+0x1a451)
    2 0x006f3426d7d2b7 in clr (+0x7d2b7)
System information:
    Wine build: wine-11.23 (Staging)
    Platform: x86_64 (guest: i386)
    Version: Windows 10
    Host system: Darwin
    Host version: 27.2.0
```

## 4. Managed Helper Unhandled Exception (`0xe0434352`, `HRESULT 0x80131502`)

```text
Unhandled exception: 0xe0434352 in 64-bit code (0x006f7a1268590d).
Stack dump hint:
  HRESULT: 0xffffffff80131502   (COR_E_ARGUMENTOUTOFRANGE / invalid argument)
```

Triggered in a Win32 automation helper when an empty HWND string was passed without input validation or a top-level `try/catch` handler.
