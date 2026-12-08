import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, "scripts", "html_to_md.py")
sys.path.insert(0, os.path.join(ROOT, "scripts"))

import html_to_md  # noqa: E402


SAMPLE_HTML = """<!doctype html>
<html>
<head><title>Sample Guide</title><style>body { color: red; }</style></head>
<body>
  <header class="navbar"><a href="/home">Home</a></header>
  <aside id="sidebar">Sidebar Noise</aside>
  <main>
    <article>
      <h1>Main Title</h1>
      <p>Intro with <strong>bold</strong>, <em>italic</em>, <code>inline()</code>, and <a href="/docs/a.html">link</a>.</p>
      <pre><code class="language-cpp">int x = 1;\nreturn x;</code></pre>
      <ul>
        <li>First item</li>
        <li>Second item</li>
      </ul>
      <table>
        <tr><th>ColA</th><th>ColB</th></tr>
        <tr><td>Val1</td><td>Val2</td></tr>
      </table>
      <blockquote><p>Quoted text</p></blockquote>
    </article>
  </main>
  <footer>Copyright Noise</footer>
  <script>console.log("hidden")</script>
</body>
</html>
"""


class TestHtmlToMd(unittest.TestCase):
    def test_bs4_strips_noise_and_converts_elements(self):
        md = html_to_md.html_to_markdown(SAMPLE_HTML, base_url="https://example.com/guide/", backend="bs4")
        self.assertIn("# Main Title", md)
        self.assertIn("**bold**", md)
        self.assertIn("*italic*", md)
        self.assertIn("`inline()`", md)
        self.assertIn("[link](https://example.com/docs/a.html)", md)
        self.assertIn("```cpp\nint x = 1;\nreturn x;\n```", md)
        self.assertIn("- First item", md)
        self.assertIn("| ColA | ColB |", md)
        self.assertIn("| Val1 | Val2 |", md)
        self.assertIn("> Quoted text", md)
        self.assertNotIn("Sidebar Noise", md)
        self.assertNotIn("Copyright Noise", md)
        self.assertNotIn("console.log", md)

    def test_trafilatura_backend(self):
        md = html_to_md.html_to_markdown(SAMPLE_HTML, base_url="https://example.com/guide/", backend="trafilatura")
        self.assertIn("Main Title", md)
        self.assertIn("https://example.com/docs/a.html", md)
        self.assertNotIn("Sidebar Noise", md)
        self.assertNotIn("Copyright Noise", md)
        self.assertNotIn("console.log", md)

    def test_raw_mode_keeps_body_noise(self):
        md = html_to_md.html_to_markdown(SAMPLE_HTML, raw=True)
        self.assertIn("Sidebar Noise", md)
        self.assertIn("Copyright Noise", md)
        self.assertNotIn("console.log", md)

    def test_stdlib_fallback(self):
        md = html_to_md.html_to_markdown(SAMPLE_HTML, stdlib_only=True, base_url="https://example.com/")
        self.assertIn("# Main Title", md)
        self.assertIn("int x = 1;", md)
        self.assertIn("| ColA | ColB |", md)
        self.assertNotIn("Sidebar Noise", md)
        self.assertNotIn("console.log", md)

    def test_cli_file_and_offline_url(self):
        with tempfile.NamedTemporaryFile("w", suffix=".html", delete=False, encoding="utf-8") as f:
            f.write(SAMPLE_HTML)
            path = f.name
        try:
            r = subprocess.run([sys.executable, SCRIPT, path], capture_output=True, text=True, encoding="utf-8")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("# Main Title", r.stdout)

            env = dict(os.environ, NVIM_OFFLINE="1")
            r_off = subprocess.run(
                [sys.executable, SCRIPT, "https://example.com/"],
                capture_output=True, text=True, encoding="utf-8", env=env,
            )
            self.assertNotEqual(r_off.returncode, 0)
            self.assertIn("offline mode", r_off.stderr)
        finally:
            os.remove(path)

    def test_search_parsers_and_bing_redirect_decode(self):
        google_html = (
            '<div><div><a href="/url?q=https://doc.qt.io/qt-6/qstring.html&sa=U">'
            '<h3>QString Class</h3></a><span>Qt Core string class</span></div></div>'
        )
        g_rows = html_to_md._parse_google_html(google_html, limit=5)
        self.assertEqual(len(g_rows), 1)
        self.assertEqual(g_rows[0]["url"], "https://doc.qt.io/qt-6/qstring.html")
        self.assertEqual(g_rows[0]["engine"], "google")

        import base64
        encoded = "a1" + base64.urlsafe_b64encode(b"https://en.wikipedia.org/wiki/Neovim").decode("ascii").rstrip("=")
        bing_html = (
            '<ul><li class="b_algo"><h2><a href="https://www.bing.com/ck/a?u=' + encoded + '">Neovim - Wikipedia</a></h2>'
            '<div class="b_caption"><p>Hyperextensible Vim-based text editor</p></div></li></ul>'
        )
        b_rows = html_to_md._parse_bing_html(bing_html, limit=5)
        self.assertEqual(len(b_rows), 1)
        self.assertEqual(b_rows[0]["url"], "https://en.wikipedia.org/wiki/Neovim")
        self.assertEqual(b_rows[0]["engine"], "bing")

        # Stdlib parsers work without bs4
        g_std = html_to_md._parse_google_html_stdlib(google_html, limit=5)
        self.assertEqual(g_std[0]["url"], "https://doc.qt.io/qt-6/qstring.html")
        b_std = html_to_md._parse_bing_html_stdlib(bing_html, limit=5)
        self.assertEqual(b_std[0]["url"], "https://en.wikipedia.org/wiki/Neovim")

    def test_netscape_cookie_header_parser(self):
        with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False, encoding="utf-8") as f:
            f.write("# Netscape HTTP Cookie File\n")
            f.write(".example.com\tTRUE\t/\tTRUE\t0\tsession\tabc123\n")
            f.write(".example.com\tTRUE\t/\tTRUE\t0\tlang\tzh\n")
            cpath = f.name
        try:
            hdr = html_to_md._read_netscape_cookie_header(cpath)
            self.assertEqual(hdr, "session=abc123; lang=zh")
        finally:
            os.remove(cpath)


if __name__ == "__main__":
    unittest.main()
