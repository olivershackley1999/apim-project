#!/usr/bin/env bash
# test-gateway.sh: drives the APIM AI gateway and demonstrates each policy.
#
# The client presents only an APIM *subscription key*. APIM authenticates to
# Azure OpenAI itself via managed identity (keyless), so no model key appears
# anywhere in this script.

set -euo pipefail

# ---- Config ----------------------------------------------------------------
# Secrets come from the environment, never from this file. Set them before
# running (see README), for example:
#   export APIM_GATEWAY="https://<your-apim>.azure-api.net"
#   export APIM_FREE_KEY="<free-test subscription key>"
#   export APIM_PREMIUM_KEY="<premium-test subscription key>"
#
# Deployment name and api-version are not secret, so they have defaults you can
# override with APIM_DEPLOYMENT and APIM_API_VERSION if yours differ.
GATEWAY="${APIM_GATEWAY:-}"
FREE_KEY="${APIM_FREE_KEY:-}"
PREMIUM_KEY="${APIM_PREMIUM_KEY:-}"
DEPLOYMENT="${APIM_DEPLOYMENT:-gpt-4.1-mini}"
API_VERSION="${APIM_API_VERSION:-2025-03-01-preview}"
# ---------------------------------------------------------------------------

# Stop early with a clear message if any secret is missing, rather than firing
# a wall of confusing 401s at the gateway.
missing=""
[ -z "$GATEWAY" ]     && missing="${missing} APIM_GATEWAY"
[ -z "$FREE_KEY" ]    && missing="${missing} APIM_FREE_KEY"
[ -z "$PREMIUM_KEY" ] && missing="${missing} APIM_PREMIUM_KEY"
if [ -n "$missing" ]; then
  echo "Missing required environment variable(s):${missing}" >&2
  echo "Set them and re-run. See the README for details." >&2
  exit 1
fi

URL="${GATEWAY}/openai/openai/deployments/${DEPLOYMENT}/chat/completions?api-version=${API_VERSION}"

# A per-run tag mixed into every prompt. The response cache keys on the exact
# request body, so without this a second run would be served entirely from the
# previous run's cache. The tag makes each run start against a cold cache.
RUN="$(date +%s)"

# Fire one chat-completion call.
#   $1 = subscription key   $2 = JSON request body
# Prints the HTTP status, the round-trip time, and the X-Cache header
# (the policy stamps "HIT" only when the response came from cache).
call() {
  local key="$1" body="$2" hdrs status cache
  hdrs="$(mktemp)"
  # -sS  : silent, but still show errors
  # -D   : dump response headers to a file (so we can read X-Cache)
  # -o   : discard the response body (we only want status/headers here)
  # -w   : write-out template -> "<http_code> <seconds>s"
  status="$(curl -sS -X POST "$URL" \
    -H "api-key: ${key}" \
    -H "Content-Type: application/json" \
    -d "$body" \
    -D "$hdrs" -o /dev/null \
    -w "%{http_code} %{time_total}s")"
  # awk (not grep) so a missing header doesn't trip pipefail; tolower() is
  # POSIX awk, so this works on the BSD awk that ships with macOS.
  cache="$(awk 'tolower($1)=="x-cache:"{print $2}' "$hdrs" | tr -d '\r')"
  rm -f "$hdrs"
  printf "  status=%s  cache=%s\n" "$status" "${cache:-MISS}"
}

echo "== throttling: free tier (500 TPM) =="
for i in $(seq 1 10); do
  # ~200 completion tokens per call, so two or three clear before the running
  # total crosses 500 and APIM returns 429. Short answers barely reach 500 and
  # the reactive counter lags enough that nothing reliably throttles.
  body="{\"messages\":[{\"role\":\"user\",\"content\":\"Write a detailed paragraph (about 150 words) on API design fact ${i} (${RUN}).\"}],\"max_completion_tokens\":200}"
  printf "free  #%2d:" "$i"; call "$FREE_KEY" "$body"
done

echo
echo "== throttling: premium tier (100k TPM) =="
# Distinct prompts from the free burst, so every call is a real cache MISS that
# reaches the model rather than replaying free's cached responses.
for i in $(seq 1 10); do
  body="{\"messages\":[{\"role\":\"user\",\"content\":\"Write a detailed paragraph (about 150 words) on premium API design fact ${i} (${RUN}).\"}],\"max_completion_tokens\":200}"
  printf "prem  #%2d:" "$i"; call "$PREMIUM_KEY" "$body"
done

echo
echo "== caching: same prompt twice =="
CACHE_BODY="{\"messages\":[{\"role\":\"user\",\"content\":\"what is APIM (${RUN})\"}],\"max_completion_tokens\":50}"
printf "call 1:"; call "$PREMIUM_KEY" "$CACHE_BODY"
sleep 1
printf "call 2:"; call "$PREMIUM_KEY" "$CACHE_BODY"

echo
echo "== caching: one character changed =="
CACHE_BODY2="{\"messages\":[{\"role\":\"user\",\"content\":\"what is apim (${RUN})\"}],\"max_completion_tokens\":50}"
printf "call 3:"; call "$PREMIUM_KEY" "$CACHE_BODY2"
