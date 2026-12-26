#!/usr/bin/env bash
# Read-only macOS diagnostic script for Windows .NET desktop apps running under
# Wine Staging when a corporate VPN (e.g. FortiClient) conflicts with
# Cloudflare WARP or leaves a stale utun route.

set -euo pipefail

INSECURE=0
TIMEOUT=6
TARGET=""

usage() {
  cat <<'EOF'
Usage: diagnose-wine-vpn.sh [--insecure] [--timeout <seconds>] <hostname-or-https-url>

Checks:
  1. HTTPS reachability (HTTP status code and latency)
  2. macOS network VPN service states (scutil --nc list)
  3. Active route interface for the target host (route -n get)
  4. Cloudflare WARP tunnel signatures on the selected utun interface
  5. Running VPN / WARP / Wine processes

Options:
  --insecure             Pass -k to curl (only for internal self-signed certs)
  --timeout <seconds>    Curl max timeout in seconds (default: 6)
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --insecure)
      INSECURE=1
      shift
      ;;
    --timeout)
      TIMEOUT="${2:-}"
      if [[ ! "$TIMEOUT" =~ ^[0-9]+$ ]]; then
        echo "ERROR: --timeout requires a positive integer." >&2
        exit 2
      fi
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [[ -n "$TARGET" ]]; then
        echo "ERROR: Unexpected extra argument: $1" >&2
        usage >&2
        exit 2
      fi
      TARGET="$1"
      shift
      ;;
  esac
done

if [[ -z "$TARGET" ]]; then
  usage >&2
  exit 2
fi

if [[ "$TARGET" == http://* || "$TARGET" == https://* ]]; then
  URL="$TARGET"
  HOST="${TARGET#*://}"
  HOST="${HOST%%/*}"
  HOST="${HOST%%:*}"
else
  HOST="$TARGET"
  URL="https://${HOST}/"
fi

echo "==> Target host: ${HOST}"
echo "==> Target URL : ${URL}"
echo

echo "--- [1/5] HTTPS Reachability ---"
CURL_ARGS=(-sS -o /dev/null -w "HTTP %{http_code} (%{time_total}s)\n" --max-time "$TIMEOUT")
if [[ "$INSECURE" -eq 1 ]]; then
  CURL_ARGS+=(-k)
  echo "NOTE: TLS verification disabled via --insecure."
fi

HTTP_OUT="$(curl "${CURL_ARGS[@]}" "$URL" 2>&1 || true)"
echo "$HTTP_OUT"
echo

echo "--- [2/5] macOS VPN Services (scutil --nc list) ---"
VPN_LIST="$(scutil --nc list 2>&1 || true)"
echo "$VPN_LIST"
echo

echo "--- [3/5] Route & Tunnel Interface ---"
ROUTE_OUT="$(route -n get "$HOST" 2>&1 || true)"
echo "$ROUTE_OUT"
IFACE="$(printf '%s\n' "$ROUTE_OUT" | awk '/interface:/ {print $2; exit}')"
WARP_DETECTED=0
if [[ -n "$IFACE" ]]; then
  echo
  echo "Interface details (${IFACE}):"
  IFCFG_OUT="$(ifconfig "$IFACE" 2>&1 || true)"
  echo "$IFCFG_OUT"
  if printf '%s\n' "$IFCFG_OUT" | grep -qE '172\.16\.0\.2|2606:4700:'; then
    WARP_DETECTED=1
  fi
fi
echo

echo "--- [4/5] Running VPN / WARP Daemons ---"
pgrep -fl "Forti|WARP|Cloudflare" 2>/dev/null || echo "(none detected)"
echo

echo "--- [5/5] Running Wine Processes ---"
pgrep -fl "wineserver|wine" 2>/dev/null | head -n 10 || echo "(none detected)"
echo

echo "--- Summary ---"
VPN_DISCONNECTED=0
if printf '%s\n' "$VPN_LIST" | grep -qi 'Disconnected'; then
  VPN_DISCONNECTED=1
fi

HTTP_ZERO=0
if printf '%s\n' "$HTTP_OUT" | grep -qE 'HTTP 000|timed out|Could not resolve'; then
  HTTP_ZERO=1
fi

if [[ "$WARP_DETECTED" -eq 1 && "$VPN_DISCONNECTED" -eq 1 ]]; then
  echo "CONFLICT DETECTED: Cloudflare WARP (${IFACE}) is capturing traffic for ${HOST}"
  echo "while a macOS VPN service is Disconnected."
  echo "Recommended fix:"
  echo "  1. Turn off Cloudflare WARP."
  echo "  2. Reconnect your corporate VPN (e.g., FortiClient)."
  echo "  3. Re-run this script to confirm an HTTP 200/3xx response."
  echo "  4. Fully quit and restart the Windows/.NET app under Wine to obtain a fresh session."
elif [[ "$HTTP_ZERO" -eq 1 ]]; then
  echo "UNREACHABLE: ${URL} could not be reached within ${TIMEOUT}s."
  echo "Check VPN state, DNS resolution, firewall rules, and any conflicting utun tunnels."
else
  echo "REACHABLE: Network path to ${HOST} responded. If your .NET Wine client still"
  echo "reports 'System.Security.SecurityException: Invalid session', restart it and sign in again."
fi
