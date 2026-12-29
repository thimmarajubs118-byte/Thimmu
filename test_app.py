import os, unittest
from unittest.mock import patch, Mock
from app import app

class T(unittest.TestCase):
    def setUp(self):
        self.c = app.test_client()
        os.environ.update(SUPABASE_URL="https://x.supabase.co", SUPABASE_ANON_KEY="k")
    def test_pages(self):
        for p in ("/", "/app.js", "/api/health"):
            r = self.c.get(p); self.assertEqual(r.status_code, 200); r.close()
    def test_guards(self):
        h = {"Authorization": "Bearer t"}
        self.assertEqual(self.c.get("/api/db/students").status_code, 401)
        self.assertEqual(self.c.get("/api/db/secret", headers=h).status_code, 405)
        self.assertEqual(self.c.delete("/api/db/students", headers=h).status_code, 400)
        self.assertEqual(self.c.post("/api/auth/login", json={}).status_code, 400)
    def test_proxy(self):
        with patch("app.requests.request", return_value=Mock(ok=True, status_code=200, content=b"[]", json=lambda: [])) as m:
            r = self.c.get("/api/db/students?order=name", headers={"Authorization": "Bearer t"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(m.call_args.kwargs["headers"]["Authorization"], "Bearer t")

if __name__ == "__main__":
    unittest.main()
