"""Flask API in front of Supabase. Row Level Security (schema.sql) enforces permissions."""
import os
import requests
from flask import Flask, jsonify, request, send_from_directory

app = Flask(__name__, static_folder=None)
# Not "public/": on Vercel that folder goes to the CDN, so Flask cannot read it.
UI = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ui")

# The publishable key is public by design; Row Level Security protects the data.
# Environment variables override these. Never put a secret/service_role key here.
SUPABASE_URL = "https://zaxluwqstbxmtwmwcftd.supabase.co"
SUPABASE_KEY = "sb_publishable_2PqoIqmJO5diuCLSfypXzg_0dRrEomW"

def config():
    return ((os.environ.get("SUPABASE_URL") or SUPABASE_URL).strip().rstrip("/"),
            (os.environ.get("SUPABASE_ANON_KEY") or SUPABASE_KEY).strip())

# table -> allowed methods (RLS still decides which rows)
TABLES = {
    "profiles": "GET PATCH", "students": "GET POST PATCH DELETE",
    "attendance": "GET POST", "payments": "GET POST", "fee_status": "GET",
    "categories": "GET POST DELETE", "workers": "GET POST PATCH",
    "availability": "GET POST DELETE", "bookings": "GET POST PATCH",
    "reviews": "GET POST",
}

def supa(method, path, token=None, **kw):
    url, key = config()
    if not url or not key:
        return jsonify(error="Set SUPABASE_URL and SUPABASE_ANON_KEY, then redeploy."), 500
    headers = {"apikey": key, **kw.pop("headers", {})}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    try:
        r = requests.request(method, url + path, headers=headers, timeout=8, **kw)
        data = r.json() if r.content else []
    except (requests.RequestException, ValueError):
        return jsonify(error="Database unreachable. Check SUPABASE_URL."), 502
    if not r.ok:
        msg = data.get("msg") or data.get("message") or data.get("error_description")
        return jsonify(error=msg or "Request failed"), r.status_code
    return jsonify(data), r.status_code

@app.get("/")
def home():
    return send_from_directory(UI, "index.html")

@app.get("/app.js")
def script():
    return send_from_directory(UI, "app.js")

@app.get("/api/health")
def health():
    # "database" is true only if schema.sql has been run and Supabase answers.
    _, status = supa("GET", "/rest/v1/categories?select=id&limit=1")
    return jsonify(ok=True, database=status == 200)

@app.post("/api/auth/<action>")
def auth(action):
    b = request.get_json(silent=True) or {}
    email, password = b.get("email"), b.get("password")
    if action not in ("login", "register") or not email or not password:
        return jsonify(error="Email and password are required."), 400
    creds = {"email": email, "password": password}
    if action == "login":
        return supa("POST", "/auth/v1/token?grant_type=password", json=creds)
    creds["data"] = {k: b.get(k, "") for k in ("full_name", "phone", "role")}
    return supa("POST", "/auth/v1/signup", json=creds)

@app.route("/api/db/<table>", methods=["GET", "POST", "PATCH", "DELETE"])
def db(table):
    token = request.headers.get("Authorization", "").removeprefix("Bearer ").strip()
    if not token:
        return jsonify(error="Please log in."), 401
    if request.method not in TABLES.get(table, "").split():
        return jsonify(error="Not allowed."), 405
    args = list(request.args.items(multi=True))
    if request.method in ("PATCH", "DELETE") and not any(v.startswith("eq.") for _, v in args):
        return jsonify(error="A row filter is required."), 400
    prefer = "return=representation"
    if "on_conflict" in request.args:
        prefer += ",resolution=merge-duplicates"
    body = request.get_json(silent=True) if request.method in ("POST", "PATCH") else None
    return supa(request.method, f"/rest/v1/{table}", token, params=args, json=body,
                headers={"Prefer": prefer})
