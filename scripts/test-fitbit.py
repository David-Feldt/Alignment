#!/usr/bin/env python3
"""Checks that a Mac app can sign in to the Google Health API and read sleep.

    python3 scripts/test-fitbit.py ~/Downloads/client_secret_XXX.json [days]

Takes the credentials file of a "Desktop app" OAuth client. Read-only, and
stores nothing: the sign-in is forgotten when this exits.
"""
import base64, hashlib, http.server, json, secrets, sys, time, urllib.error, urllib.parse, urllib.request, webbrowser
from datetime import date, datetime, timedelta

API = "https://health.googleapis.com/v4/users/me"
SCOPE = " ".join("https://www.googleapis.com/auth/googlehealth." + name for name in (
    "sleep.readonly", "health_metrics_and_measurements.readonly", "activity_and_fitness.readonly"))


def fetch(url, token=None, form=None):
    request = urllib.request.Request(
        url, data=urllib.parse.urlencode(form).encode() if form else None,
        headers={"Authorization": "Bearer " + token} if token else {})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        sys.exit("Google said %d: %s" % (error.code, error.read().decode(errors="replace")[:1500]))


def wait_for_code(server, state, timeout=300):
    """The browser comes back to this Mac only, with a one-time code."""
    server.result, server.timeout = None, 1
    deadline = time.monotonic() + timeout
    while server.result is None and time.monotonic() < deadline:
        server.handle_request()
    result = server.result or sys.exit("Nobody signed in within five minutes.")
    if "error" in result:
        sys.exit("Sign-in was refused: " + result["error"][0])
    return result["code"][0]


def callback(state):
    class Callback(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            query = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            ok = query.get("state") == [state] and ("code" in query or "error" in query)
            if ok:
                self.server.result = query
            self.send_response(200 if ok else 404)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.end_headers()
            self.wfile.write(b"Done. Go back to the terminal." if ok else b"Not found")

        def log_message(self, *_):
            pass  # the request line holds the code
    return Callback


def sign_in(path):
    with open(path) as file:
        client = json.load(file).get("installed")
    if not client:
        sys.exit('That client isn\'t a "Desktop app" one. Create one of those and download its JSON.')
    state, verifier = secrets.token_urlsafe(24), secrets.token_urlsafe(48)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    with http.server.HTTPServer(("127.0.0.1", 0), callback(state)) as server:
        redirect = "http://127.0.0.1:%d" % server.server_port
        webbrowser.open("https://accounts.google.com/o/oauth2/v2/auth?" + urllib.parse.urlencode({
            "client_id": client["client_id"], "redirect_uri": redirect, "response_type": "code", "scope": SCOPE,
            "state": state, "code_challenge": challenge, "code_challenge_method": "S256",
            "access_type": "offline", "prompt": "consent"}))
        print("Sign in using the browser window that just opened…")
        code = wait_for_code(server, state)
    return fetch("https://oauth2.googleapis.com/token", form={
        "client_id": client["client_id"], "client_secret": client["client_secret"], "code": code,
        "code_verifier": verifier, "grant_type": "authorization_code", "redirect_uri": redirect})


def local(interval, edge):
    offset = float(interval.get(edge + "UtcOffset", "0s").rstrip("s"))
    return datetime.strptime(interval[edge + "Time"][:19], "%Y-%m-%dT%H:%M:%S") + timedelta(seconds=offset)


def nights(token, days):
    since, page, found = date.today() - timedelta(days=days), None, {}
    while True:
        query = {"filter": 'sleep.interval.civil_end_time >= "%s"' % since, "pageSize": 25}
        if page:
            query["pageToken"] = page
        reply = fetch(API + "/dataTypes/sleep/dataPoints:reconcile?" + urllib.parse.urlencode(query), token)
        for point in reply.get("dataPoints", []):
            sleep = point["sleep"]
            found.setdefault(local(sleep["interval"], "end").date(), []).append(sleep)
        page = reply.get("nextPageToken")
        if not page:
            return since, found


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    tokens = sign_in(sys.argv[1])
    print("Signed in. Lasting access:", "yes" if tokens.get("refresh_token") else "NO")
    fetch(API + "/identity", tokens["access_token"])
    print("Google Health account: linked\n")
    since, found = nights(tokens["access_token"], int(sys.argv[2]) if len(sys.argv) > 2 else 35)
    day = since
    while day <= date.today():
        for sleep in found.get(day, []):
            minutes = int(sleep.get("summary", {}).get("minutesAsleep", 0))
            print("%s  %s to %s  %.1f h asleep" % (
                day, *(local(sleep["interval"], edge).strftime("%H:%M") for edge in ("start", "end")), minutes / 60))
        if day not in found:
            print("%s  nothing recorded" % day)
        day += timedelta(days=1)


if __name__ == "__main__":
    main()
