#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""html_to_md.py -- Filter HTML (file, stdin, or URL) into clean GFM Markdown.

Usage:
  html_to_md.py [--raw] [--base-url URL] [--stdlib-only] [source]

  source:
    - omitted or "-": read HTML from stdin
    - http:// or https://: fetch web page (blocked when NVIM_OFFLINE=1)
    - local file path: read HTML file from disk

Uses BeautifulSoup4 when available and falls back to Python stdlib html.parser.
"""

import argparse
import base64
import gzip
import hashlib
import json
import mimetypes
import os
import re
import shutil
import subprocess
import sys
import tempfile
from html.parser import HTMLParser
from http.client import HTTPException
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, quote_plus, unquote, urljoin, urlparse
from urllib.request import Request, urlopen

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

ALWAYS_SKIP_TAGS = {
    "script", "style", "noscript", "svg", "iframe", "canvas",
    "template", "head", "meta", "link", "object", "embed",
}

NOISE_TAGS = {"nav", "header", "footer", "aside", "form"}

NOISE_ATTR_RE = re.compile(
    r"(?:^|[\s_-])(?:sidebar|navbar|topbar|breadcrumb|footer|header|"
    r"cookie|banner|advert|ads|promo|pagination|prevnext|feedback|"
    r"share|social|comment|menu|drawer|modal|popup|qds-page-header|"
    r"c-navigation|c-copy-notice|theme-switch|hamburger)(?:$|[\s_-])",
    re.IGNORECASE,
)

LANG_RE = re.compile(r"(?:language|lang)-([a-zA-Z0-9_+#.-]+)")


def is_offline():
    val = (os.environ.get("NVIM_OFFLINE") or "").strip().lower()
    return val in ("1", "true", "yes")


def _read_netscape_cookie_header(cookie_file):
    if not cookie_file or not os.path.isfile(cookie_file):
        return ""
    pairs = []
    try:
        with open(cookie_file, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                s = line.strip()
                if not s or s.startswith("#"):
                    continue
                parts = s.split("\t")
                if len(parts) >= 7 and parts[5]:
                    pairs.append(f"{parts[5]}={parts[6]}")
    except OSError:
        return ""
    return "; ".join(pairs)


def _fetch_bytes_curl(url, headers, timeout=20, cookie_file=None):
    curl = shutil.which("curl")
    if not curl:
        raise RuntimeError("curl not found")
    fd, tmp_path = tempfile.mkstemp(prefix="htmlview_curl_")
    os.close(fd)
    try:
        cmd = [
            curl, "-fsSL", "--compressed",
            "--connect-timeout", str(min(10, timeout)),
            "--max-time", str(timeout),
            "--retry", "2", "--retry-delay", "1",
            "-o", tmp_path,
            "-w", "%{url_effective}\t%{content_type}",
        ]
        if cookie_file and os.path.isfile(cookie_file):
            cmd.extend(["-b", cookie_file, "-c", cookie_file])
        for k, v in headers.items():
            if k.lower() == "accept-encoding":
                continue
            cmd.extend(["-H", f"{k}: {v}"])
        cmd.append(url)
        res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
        if res.returncode != 0:
            raise RuntimeError((res.stderr or f"curl exit {res.returncode}").strip())
        with open(tmp_path, "rb") as f:
            data = f.read()
        meta = (res.stdout or "").strip()
        final_url, content_type = url, ""
        if "\t" in meta:
            parts = meta.split("\t", 1)
            final_url = parts[0].strip() or url
            content_type = parts[1].strip()
        elif meta:
            final_url = meta
        return data, final_url, content_type
    finally:
        if os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass


def _fetch_bytes_urllib3(url, headers, timeout=20):
    import urllib3

    http = urllib3.PoolManager()
    resp = http.request("GET", url, headers=headers, timeout=float(timeout), retries=2)
    if resp.status >= 400:
        raise RuntimeError(f"HTTP {resp.status}")
    final_url = resp.geturl() if hasattr(resp, "geturl") else url
    content_type = resp.headers.get("Content-Type") or ""
    return resp.data, final_url, content_type


def _fetch_bytes_urllib(url, headers, timeout=20, attempts=2):
    last_err = None
    for _ in range(max(1, attempts)):
        try:
            req = Request(url, headers=headers)
            with urlopen(req, timeout=timeout) as resp:
                raw = resp.read()
                enc = (resp.headers.get("Content-Encoding") or "").lower()
                if "gzip" in enc:
                    raw = gzip.decompress(raw)
                content_type = resp.headers.get("Content-Type") or ""
                return raw, resp.geturl(), content_type
        except HTTPError as exc:
            last_err = exc
            if 400 <= exc.code < 500:
                break
        except (URLError, HTTPException, OSError, ValueError) as exc:
            last_err = exc
    raise RuntimeError(str(last_err or "urllib failed"))


def _extract_charset(content_type):
    m = re.search(r"charset=([^\s;]+)", content_type or "", re.IGNORECASE)
    return m.group(1).strip("\"'") if m else "utf-8"


def _fetch_bytes(url, headers, timeout=20, attempts=2, cookie_file=None):
    req_headers = dict(headers)
    if cookie_file:
        cookie_hdr = _read_netscape_cookie_header(cookie_file)
        if cookie_hdr and "Cookie" not in req_headers:
            req_headers["Cookie"] = cookie_hdr
    errors = []
    for name, fn in (
        ("curl", lambda: _fetch_bytes_curl(url, headers, timeout=timeout, cookie_file=cookie_file)),
        ("urllib3", lambda: _fetch_bytes_urllib3(url, req_headers, timeout=timeout)),
        ("urllib", lambda: _fetch_bytes_urllib(url, req_headers, timeout=timeout, attempts=attempts)),
    ):
        try:
            data, final_url, content_type = fn()
            if data:
                return data, final_url, content_type
            errors.append(f"{name}: empty response")
        except ImportError:
            continue
        except Exception as exc:
            errors.append(f"{name}: {exc}")
    raise RuntimeError("failed to fetch %s: %s" % (url, "; ".join(errors)))


def fetch_url(url, timeout=20, attempts=2, cookie_file=None):
    if is_offline():
        raise RuntimeError("offline mode enabled (NVIM_OFFLINE=1); refusing to fetch " + url)
    headers = {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36",
        "Accept-Encoding": "gzip",
        "Accept": "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8",
    }
    data, final_url, content_type = _fetch_bytes(
        url, headers, timeout=timeout, attempts=attempts, cookie_file=cookie_file
    )
    charset = _extract_charset(content_type)
    return data.decode(charset, errors="replace"), final_url


def fetch_image(url, timeout=20, attempts=2, cookie_file=None):
    cache_dir = os.path.join(tempfile.gettempdir(), "nvim-htmlview-images")
    digest = hashlib.sha256(url.encode("utf-8")).hexdigest()[:16]
    if os.path.isdir(cache_dir):
        for fname in os.listdir(cache_dir):
            if fname.startswith(digest + "."):
                existing = os.path.join(cache_dir, fname)
                if os.path.isfile(existing) and os.path.getsize(existing) > 0:
                    return existing

    if is_offline():
        raise RuntimeError("offline mode enabled (NVIM_OFFLINE=1); refusing to fetch image " + url)
    headers = {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36",
        "Accept": "image/*,*/*;q=0.8",
    }
    data, _, raw_ct = _fetch_bytes(
        url, headers, timeout=timeout, attempts=attempts, cookie_file=cookie_file
    )
    content_type = (raw_ct or "").split(";")[0].strip().lower()

    ext = os.path.splitext(urlparse(url).path)[1].lower()
    if ext not in (".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".svg", ".ico", ".avif"):
        guessed = mimetypes.guess_extension(content_type) or ""
        ext = ".jpg" if guessed == ".jpe" else (guessed or ".png")

    os.makedirs(cache_dir, exist_ok=True)
    dest = os.path.join(cache_dir, digest + ext)
    tmp = "%s.tmp.%d" % (dest, os.getpid())
    try:
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, dest)
    finally:
        if os.path.exists(tmp):
            try:
                os.remove(tmp)
            except OSError:
                pass
    return dest


def _clean_markdown(text):
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    text = re.sub(r"[ \t]+\n", "\n", text)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip() + "\n"


def _resolve_url(href, base_url):
    href = (href or "").strip()
    if not href or href.lower().startswith("javascript:"):
        return ""
    if base_url:
        return urljoin(base_url, href)
    return href


def _extract_code_lang(classes):
    if not classes:
        return ""
    if isinstance(classes, (list, tuple)):
        joined = " ".join(str(c) for c in classes)
    else:
        joined = str(classes)
    m = LANG_RE.search(joined)
    return m.group(1).lower() if m else ""


# ---------------- BeautifulSoup4 backend ----------------

def _is_noise_tag(tag):
    name = (tag.name or "").lower()
    if name in ALWAYS_SKIP_TAGS or name in NOISE_TAGS:
        return True
    role = (tag.get("role") or "").lower()
    if role in ("navigation", "banner", "contentinfo", "complementary", "search"):
        return True
    if tag.get("aria-hidden") == "true":
        return True
    cls = " ".join(tag.get("class") or [])
    el_id = tag.get("id") or ""
    if (cls and NOISE_ATTR_RE.search(cls)) or (el_id and NOISE_ATTR_RE.search(el_id)):
        return True
    return False


def _pick_root_bs4(soup, raw=False):
    if raw:
        return soup.body or soup
    for selector in (
        lambda s: s.find("article"),
        lambda s: s.find("main"),
        lambda s: s.find(attrs={"role": "main"}),
    ):
        cand = selector(soup)
        if cand is not None and len(cand.get_text(strip=True)) >= 40:
            return cand
    return soup.body or soup


def _render_table_bs4(table, base_url):
    rows = []
    for tr in table.find_all("tr"):
        cells = []
        for cell in tr.find_all(["th", "td"], recursive=False):
            txt = re.sub(r"\s+", " ", _render_inline_bs4(cell, base_url)).strip()
            cells.append(txt.replace("|", "\\|"))
        if cells:
            rows.append(cells)
    if not rows:
        return ""
    ncol = max(len(r) for r in rows)
    out = []
    header = rows[0] + [""] * (ncol - len(rows[0]))
    out.append("| " + " | ".join(header) + " |")
    out.append("|" + "|".join([" --- "] * ncol) + "|")
    for r in rows[1:]:
        padded = r + [""] * (ncol - len(r))
        out.append("| " + " | ".join(padded) + " |")
    return "\n" + "\n".join(out) + "\n\n"


def _render_inline_bs4(node, base_url):
    from bs4 import NavigableString, Tag

    parts = []
    for child in node.children:
        if isinstance(child, NavigableString):
            parts.append(re.sub(r"\s+", " ", str(child)))
        elif isinstance(child, Tag):
            name = child.name.lower()
            if name in ALWAYS_SKIP_TAGS:
                continue
            if name == "br":
                parts.append("  \n")
            elif name == "code":
                txt = child.get_text()
                fence = "``" if "`" in txt else "`"
                parts.append(f"{fence}{txt}{fence}")
            elif name in ("strong", "b"):
                inner = _render_inline_bs4(child, base_url).strip()
                if inner:
                    parts.append(f"**{inner}**")
            elif name in ("em", "i"):
                inner = _render_inline_bs4(child, base_url).strip()
                if inner:
                    parts.append(f"*{inner}*")
            elif name == "a":
                inner = _render_inline_bs4(child, base_url).strip()
                href = _resolve_url(child.get("href"), base_url)
                if href and inner:
                    parts.append(f"[{inner}]({href})")
                elif inner:
                    parts.append(inner)
            elif name == "img":
                alt = (child.get("alt") or "").strip()
                src = _resolve_url(child.get("src"), base_url)
                if src:
                    parts.append(f"![{alt or 'image'}]({src})")
                elif alt:
                    parts.append(f"[{alt}]")
            else:
                parts.append(_render_inline_bs4(child, base_url))
    return "".join(parts)


def _render_node_bs4(node, base_url, list_depth=0):
    from bs4 import NavigableString, Tag

    if isinstance(node, NavigableString):
        txt = re.sub(r"\s+", " ", str(node))
        return txt if txt.strip() else ""

    if not isinstance(node, Tag):
        return ""

    name = node.name.lower()
    if name in ALWAYS_SKIP_TAGS:
        return ""

    if name in ("h1", "h2", "h3", "h4", "h5", "h6"):
        level = int(name[1])
        txt = re.sub(r"\s+", " ", _render_inline_bs4(node, base_url)).strip()
        return f"\n{'#' * level} {txt}\n\n" if txt else ""

    if name == "pre":
        code_el = node.find("code")
        lang = _extract_code_lang((code_el.get("class") if code_el else None) or node.get("class"))
        code_text = (code_el or node).get_text().strip("\n")
        return f"\n```{lang}\n{code_text}\n```\n\n"

    if name == "table":
        return _render_table_bs4(node, base_url)

    if name == "blockquote":
        inner = _clean_markdown("".join(_render_node_bs4(c, base_url, list_depth) for c in node.children)).strip()
        if not inner:
            return ""
        quoted = "\n".join("> " + line if line else ">" for line in inner.split("\n"))
        return f"\n{quoted}\n\n"

    if name in ("ul", "ol"):
        lines = []
        idx = 1
        indent = "  " * list_depth
        for li in node.find_all("li", recursive=False):
            prefix = f"{idx}. " if name == "ol" else "- "
            idx += 1
            sub_lists = []
            inline_parts = []
            for c in li.children:
                if isinstance(c, Tag) and c.name.lower() in ("ul", "ol"):
                    sub_lists.append(_render_node_bs4(c, base_url, list_depth + 1).strip("\n"))
                else:
                    inline_parts.append(_render_node_bs4(c, base_url, list_depth))
            item_txt = re.sub(r"\n+", " ", "".join(inline_parts)).strip()
            if item_txt:
                lines.append(f"{indent}{prefix}{item_txt}")
            for sl in sub_lists:
                if sl:
                    lines.append(sl)
        return ("\n" + "\n".join(lines) + "\n\n") if lines else ""

    if name == "hr":
        return "\n---\n\n"

    if name == "p":
        txt = re.sub(r"[ \t]+", " ", _render_inline_bs4(node, base_url)).strip()
        return f"\n{txt}\n\n" if txt else ""

    if name in ("a", "code", "strong", "b", "em", "i", "img", "br"):
        return _render_inline_bs4(node.parent, base_url) if node.parent is None else _render_single_inline_bs4(node, base_url)

    out = "".join(_render_node_bs4(c, base_url, list_depth) for c in node.children)
    if name in ("div", "section", "article", "main", "dt", "dd", "figcaption"):
        return f"\n{out}\n" if out.strip() else ""
    return out


def _render_single_inline_bs4(tag, base_url):
    from bs4 import BeautifulSoup

    wrapper = BeautifulSoup("", "html.parser").new_tag("span")
    # Render tag without mutating tree
    name = tag.name.lower()
    if name == "br":
        return "  \n"
    if name == "code":
        txt = tag.get_text()
        fence = "``" if "`" in txt else "`"
        return f"{fence}{txt}{fence}"
    if name in ("strong", "b"):
        inner = _render_inline_bs4(tag, base_url).strip()
        return f"**{inner}**" if inner else ""
    if name in ("em", "i"):
        inner = _render_inline_bs4(tag, base_url).strip()
        return f"*{inner}*" if inner else ""
    if name == "a":
        inner = _render_inline_bs4(tag, base_url).strip()
        href = _resolve_url(tag.get("href"), base_url)
        if href and inner:
            return f"[{inner}]({href})"
        return inner
    if name == "img":
        alt = (tag.get("alt") or "").strip()
        src = _resolve_url(tag.get("src"), base_url)
        return f"![{alt or 'image'}]({src})" if src else (f"[{alt}]" if alt else "")
    _ = wrapper
    return _render_inline_bs4(tag, base_url)


def convert_bs4(html, raw=False, base_url=""):
    from bs4 import BeautifulSoup, Comment

    parser = "lxml"
    try:
        soup = BeautifulSoup(html, parser)
    except Exception:
        soup = BeautifulSoup(html, "html.parser")

    for c in soup.find_all(string=lambda s: isinstance(s, Comment)):
        c.extract()

    title = ""
    if soup.title and soup.title.string:
        title = soup.title.string.strip()

    root = _pick_root_bs4(soup, raw=raw)
    if not raw:
        for tag in list(root.find_all(True)):
            if tag is root or tag.parent is None:
                continue
            if _is_noise_tag(tag):
                tag.decompose()
    else:
        for tag in list(root.find_all(list(ALWAYS_SKIP_TAGS))):
            tag.decompose()

    md = _clean_markdown(_render_node_bs4(root, base_url))
    if title and not md.lstrip().startswith("# "):
        md = f"# {title}\n\n" + md
    return md


# ---------------- Stdlib fallback backend ----------------

class _StdlibMarkdownExtractor(HTMLParser):
    HEADINGS = {"h1": "# ", "h2": "## ", "h3": "### ", "h4": "#### ", "h5": "##### ", "h6": "###### "}
    BLOCK = {"p", "div", "section", "article", "main", "li", "tr", "hr", "blockquote", "pre", "dt", "dd"}

    def __init__(self, raw=False, base_url=""):
        super().__init__(convert_charrefs=True)
        self.raw = raw
        self.base_url = base_url
        self.parts = []
        self.skip_tag = None
        self.skip_depth = 0
        self.pre = 0
        self.code = 0
        self.link_href = None
        self.link_buf = []
        self.in_table = 0
        self.row_cells = []
        self.cell_active = False
        self.cell = []
        self.header_done = False

    def _flush_row(self):
        if not self.row_cells:
            return
        ncol = len(self.row_cells)
        self.parts.append("\n| " + " | ".join(c.replace("|", "\\|") for c in self.row_cells) + " |")
        if not self.header_done:
            self.parts.append("\n|" + "|".join([" --- "] * ncol) + "|")
            self.header_done = True
        self.row_cells = []

    def handle_starttag(self, tag, attrs):
        tag = tag.lower()
        if self.skip_tag:
            if tag == self.skip_tag:
                self.skip_depth += 1
            return
        attrs_d = dict(attrs or {})
        cls = attrs_d.get("class") or ""
        el_id = attrs_d.get("id") or ""
        if tag in ALWAYS_SKIP_TAGS or (
            not self.raw and (
                tag in NOISE_TAGS
                or (cls and NOISE_ATTR_RE.search(cls))
                or (el_id and NOISE_ATTR_RE.search(el_id))
            )
        ):
            self.skip_tag = tag
            self.skip_depth = 1
            return

        if tag == "table":
            self.in_table += 1
            self.header_done = False
            return
        if self.in_table:
            if tag == "tr":
                self._flush_row()
                return
            if tag in ("th", "td"):
                self.cell_active = True
                self.cell = []
                return

        if tag == "pre":
            self.pre += 1
            self.parts.append("\n```\n")
        elif tag == "code" and not self.pre:
            self.code += 1
            self.parts.append("`")
        elif tag in ("strong", "b") and not self.pre:
            self.parts.append("**")
        elif tag in ("em", "i") and not self.pre:
            self.parts.append("*")
        elif tag in self.HEADINGS:
            self.parts.append("\n" + self.HEADINGS[tag])
        elif tag == "li":
            self.parts.append("\n- ")
        elif tag == "hr":
            self.parts.append("\n---\n")
        elif tag == "a":
            self.link_href = _resolve_url(attrs_d.get("href"), self.base_url)
            self.link_buf = []
        elif tag == "br":
            self.parts.append("  \n")
        elif tag in self.BLOCK:
            self.parts.append("\n")

    def handle_endtag(self, tag):
        tag = tag.lower()
        if self.skip_tag:
            if tag == self.skip_tag:
                self.skip_depth -= 1
                if self.skip_depth <= 0:
                    self.skip_tag = None
                    self.skip_depth = 0
            return

        if self.in_table:
            if tag in ("th", "td") and self.cell_active:
                self.cell_active = False
                self.row_cells.append(re.sub(r"\s+", " ", "".join(self.cell)).strip())
                self.cell = []
                return
            if tag == "tr":
                self._flush_row()
                return
            if tag == "table":
                self._flush_row()
                self.in_table = max(0, self.in_table - 1)
                self.header_done = False
                self.parts.append("\n\n")
                return

        if tag == "pre":
            self.pre = max(0, self.pre - 1)
            self.parts.append("\n```\n\n")
        elif tag == "code" and not self.pre:
            self.code = max(0, self.code - 1)
            self.parts.append("`")
        elif tag in ("strong", "b") and not self.pre:
            self.parts.append("**")
        elif tag in ("em", "i") and not self.pre:
            self.parts.append("*")
        elif tag == "a" and self.link_href is not None:
            txt = re.sub(r"\s+", " ", "".join(self.link_buf)).strip()
            if txt and self.link_href:
                self.parts.append(f"[{txt}]({self.link_href})")
            elif txt:
                self.parts.append(txt)
            self.link_href = None
            self.link_buf = []
        elif tag in self.HEADINGS or tag in self.BLOCK:
            self.parts.append("\n")

    def handle_data(self, data):
        if self.skip_tag:
            return
        if self.cell_active:
            self.cell.append(data)
        elif self.link_href is not None:
            self.link_buf.append(data)
        elif self.pre:
            self.parts.append(data)
        elif data.strip():
            self.parts.append(re.sub(r"\s+", " ", data))


def convert_stdlib(html, raw=False, base_url=""):
    ex = _StdlibMarkdownExtractor(raw=raw, base_url=base_url)
    ex.feed(html)
    ex.close()
    return _clean_markdown("".join(ex.parts))


def convert_trafilatura(html, base_url=""):
    import trafilatura

    extracted = trafilatura.extract(
        html,
        url=base_url or None,
        output_format="markdown",
        include_links=True,
        include_tables=True,
        include_images=True,
        include_formatting=True,
        favor_recall=True,
    )
    if not extracted or not extracted.strip():
        return None
    md = _clean_markdown(extracted)
    # Resolve relative markdown links/images if base_url is provided
    if base_url:
        def _fix_md_url(m):
            prefix, label, target = m.group(1), m.group(2), m.group(3).strip()
            resolved = _resolve_url(target, base_url)
            return f"{prefix}[{label}]({resolved or target})"
        md = re.sub(r"(!?)\[([^\]]*)\]\(([^)\s]+)\)", _fix_md_url, md)
    return md


def html_to_markdown(html, raw=False, base_url="", stdlib_only=False, backend="auto"):
    if stdlib_only or backend == "stdlib":
        return convert_stdlib(html, raw=raw, base_url=base_url)

    if not raw and backend in ("auto", "trafilatura"):
        try:
            md = convert_trafilatura(html, base_url=base_url)
            if md:
                return md
        except ImportError:
            if backend == "trafilatura":
                raise
        except Exception:
            if backend == "trafilatura":
                raise

    if backend in ("auto", "bs4"):
        try:
            import bs4  # noqa: F401
            return convert_bs4(html, raw=raw, base_url=base_url)
        except ImportError:
            if backend == "bs4":
                raise

    return convert_stdlib(html, raw=raw, base_url=base_url)


# ---------------- Web search (Google -> Bing fallback) ----------------

def _decode_google_href(href):
    href = (href or "").strip()
    if href.startswith("/url?"):
        qs = parse_qs(urlparse(href).query)
        target = (qs.get("q") or qs.get("url") or [""])[0]
        return target.strip()
    if re.match(r"^https?://", href, re.IGNORECASE):
        return href
    return ""


def _decode_bing_href(href):
    href = (href or "").strip()
    if not href:
        return ""
    parsed = urlparse(href)
    if parsed.netloc.endswith("bing.com") and parsed.path.startswith("/ck/a"):
        u_vals = parse_qs(parsed.query).get("u") or []
        if u_vals and u_vals[0].startswith("a1"):
            raw = u_vals[0][2:]
            pad = "=" * (-len(raw) % 4)
            try:
                decoded = base64.urlsafe_b64decode(raw + pad).decode("utf-8", errors="ignore").strip()
                if re.match(r"^https?://", decoded, re.IGNORECASE):
                    return decoded
            except Exception:
                pass
    return href


def _decode_ddg_href(href):
    href = (href or "").strip()
    if not href:
        return ""
    if href.startswith("//"):
        href = "https:" + href
    parsed = urlparse(href)
    if "duckduckgo.com" in parsed.netloc and parsed.path.startswith("/l/"):
        uddg = (parse_qs(parsed.query).get("uddg") or [""])[0]
        if uddg:
            return unquote(uddg)
    return href


class _StdlibAnchorCollector(HTMLParser):
    """Lightweight stdlib HTML anchor extractor used when bs4 is unavailable."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.links = []
        self._in_a = False
        self._href = ""
        self._cls = ""
        self._text = []

    def handle_starttag(self, tag, attrs):
        if tag.lower() == "a":
            d = dict(attrs or {})
            self._in_a = True
            self._href = d.get("href") or ""
            self._cls = d.get("class") or ""
            self._text = []

    def handle_endtag(self, tag):
        if tag.lower() == "a" and self._in_a:
            txt = re.sub(r"\s+", " ", "".join(self._text)).strip()
            self.links.append((self._href, txt, self._cls))
            self._in_a = False
            self._href = ""
            self._cls = ""
            self._text = []

    def handle_data(self, data):
        if self._in_a:
            self._text.append(data)


def _parse_google_html_stdlib(html, limit=10):
    c = _StdlibAnchorCollector()
    c.feed(html)
    c.close()
    results, seen = [], set()
    for href, title, _ in c.links:
        url = _decode_google_href(href)
        if not url or not re.match(r"^https?://", url, re.IGNORECASE):
            continue
        host = urlparse(url).netloc.lower()
        if any(bad in host for bad in ("google.com", "googleusercontent.com", "gstatic.com", "accounts.google")):
            continue
        if not title or len(title) < 2 or url in seen:
            continue
        seen.add(url)
        results.append({"title": title, "url": url, "snippet": "", "engine": "google"})
        if len(results) >= limit:
            break
    return results


def _parse_bing_html_stdlib(html, limit=10):
    results, seen = [], set()
    for block in re.findall(r'<li[^>]*class="[^"]*b_algo[^"]*"[^>]*>(.*?)</li>', html, re.IGNORECASE | re.DOTALL):
        m = re.search(r'<h2[^>]*>.*?<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>', block, re.IGNORECASE | re.DOTALL)
        if not m:
            continue
        url = _decode_bing_href(m.group(1))
        title = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", m.group(2))).strip()
        if not url or not title or url in seen:
            continue
        seen.add(url)
        p_m = re.search(r"<p[^>]*>(.*?)</p>", block, re.IGNORECASE | re.DOTALL)
        snippet = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", p_m.group(1))).strip()[:180] if p_m else ""
        results.append({"title": title, "url": url, "snippet": snippet, "engine": "bing"})
        if len(results) >= limit:
            break
    return results


def _parse_ddg_html_stdlib(html, limit=10):
    c = _StdlibAnchorCollector()
    c.feed(html)
    c.close()
    results, seen = [], set()
    for href, title, cls in c.links:
        if "result__a" not in cls:
            continue
        url = _decode_ddg_href(href)
        if not url or not title or url in seen:
            continue
        seen.add(url)
        results.append({"title": title, "url": url, "snippet": "", "engine": "ddg"})
        if len(results) >= limit:
            break
    return results


def _parse_google_html(html, limit=10):
    try:
        from bs4 import BeautifulSoup
    except ImportError:
        return _parse_google_html_stdlib(html, limit=limit)

    soup = BeautifulSoup(html, "html.parser")
    results = []
    seen = set()
    for a in soup.find_all("a", href=True):
        url = _decode_google_href(a.get("href"))
        if not url or not re.match(r"^https?://", url, re.IGNORECASE):
            continue
        host = urlparse(url).netloc.lower()
        if any(bad in host for bad in ("google.com", "googleusercontent.com", "gstatic.com", "accounts.google")):
            continue
        h3 = a.find("h3")
        title = re.sub(r"\s+", " ", (h3.get_text(" ", strip=True) if h3 else a.get_text(" ", strip=True))).strip()
        if not title or len(title) < 2 or url in seen:
            continue
        seen.add(url)
        snippet = ""
        block = a.find_parent("div")
        if block and block.parent:
            full_txt = re.sub(r"\s+", " ", block.parent.get_text(" ", strip=True))
            if full_txt.startswith(title):
                full_txt = full_txt[len(title):].strip()
            snippet = full_txt[:180]
        results.append({"title": title, "url": url, "snippet": snippet, "engine": "google"})
        if len(results) >= limit:
            break
    return results


def _parse_bing_html(html, limit=10):
    try:
        from bs4 import BeautifulSoup
    except ImportError:
        return _parse_bing_html_stdlib(html, limit=limit)

    soup = BeautifulSoup(html, "html.parser")
    results = []
    seen = set()
    for item in soup.select("li.b_algo"):
        a = item.select_one("h2 a[href]")
        if not a:
            continue
        url = _decode_bing_href(a.get("href"))
        title = re.sub(r"\s+", " ", a.get_text(" ", strip=True)).strip()
        if not url or not title or url in seen:
            continue
        seen.add(url)
        p = item.select_one(".b_caption p") or item.find("p")
        snippet = re.sub(r"\s+", " ", p.get_text(" ", strip=True)).strip()[:180] if p else ""
        results.append({"title": title, "url": url, "snippet": snippet, "engine": "bing"})
        if len(results) >= limit:
            break
    return results


def _parse_ddg_html(html, limit=10):
    try:
        from bs4 import BeautifulSoup
    except ImportError:
        return _parse_ddg_html_stdlib(html, limit=limit)

    soup = BeautifulSoup(html, "html.parser")
    results = []
    seen = set()
    for item in soup.select(".result"):
        a = item.select_one("a.result__a[href]")
        if not a:
            continue
        url = _decode_ddg_href(a.get("href"))
        title = re.sub(r"\s+", " ", a.get_text(" ", strip=True)).strip()
        if not url or not title or url in seen:
            continue
        seen.add(url)
        snip_el = item.select_one(".result__snippet")
        snippet = re.sub(r"\s+", " ", snip_el.get_text(" ", strip=True)).strip()[:180] if snip_el else ""
        results.append({"title": title, "url": url, "snippet": snippet, "engine": "ddg"})
        if len(results) >= limit:
            break
    return results


def search_google(query, limit=10):
    # If official Google Custom Search API credentials are set, prefer them.
    api_key = (os.environ.get("GOOGLE_API_KEY") or "").strip()
    cse_id = (os.environ.get("GOOGLE_CSE_ID") or "").strip()
    if api_key and cse_id:
        url = (
            "https://www.googleapis.com/customsearch/v1?key="
            + quote_plus(api_key)
            + "&cx="
            + quote_plus(cse_id)
            + "&num="
            + str(min(max(limit, 1), 10))
            + "&q="
            + quote_plus(query)
        )
        raw, _ = fetch_url(url, timeout=12, attempts=2)
        payload = json.loads(raw)
        out = []
        for item in payload.get("items") or []:
            u = (item.get("link") or "").strip()
            t = (item.get("title") or "").strip()
            if u and t:
                out.append({
                    "title": t,
                    "url": u,
                    "snippet": re.sub(r"\s+", " ", item.get("snippet") or "").strip()[:180],
                    "engine": "google",
                })
        return out

    url = "https://www.google.com/search?q=" + quote_plus(query) + "&num=" + str(limit) + "&gbv=1&hl=zh-CN"
    html, _ = fetch_url(url, timeout=10, attempts=1)
    return _parse_google_html(html, limit=limit)


def search_bing(query, limit=10):
    last_err = None
    for host in ("https://www.bing.com/search", "https://cn.bing.com/search"):
        try:
            url = host + "?q=" + quote_plus(query) + "&count=" + str(limit)
            html, _ = fetch_url(url, timeout=12, attempts=2)
            rows = _parse_bing_html(html, limit=limit)
            if rows:
                return rows
        except Exception as exc:
            last_err = exc
            continue
    if last_err:
        raise last_err
    return []


def search_ddg(query, limit=10):
    url = "https://html.duckduckgo.com/html/?q=" + quote_plus(query)
    html, _ = fetch_url(url, timeout=12, attempts=2)
    return _parse_ddg_html(html, limit=limit)


def search_wiki(query, limit=10):
    lang = "zh" if re.search(r"[\u4e00-\u9fff]", query) else "en"
    url = (
        f"https://{lang}.wikipedia.org/w/api.php?action=opensearch&format=json&limit="
        + str(limit)
        + "&search="
        + quote_plus(query)
    )
    raw, _ = fetch_url(url, timeout=12, attempts=2)
    data = json.loads(raw)
    titles = data[1] if len(data) > 1 else []
    descs = data[2] if len(data) > 2 else []
    urls = data[3] if len(data) > 3 else []
    out = []
    for i in range(min(len(titles), len(urls))):
        out.append({
            "title": titles[i],
            "url": urls[i],
            "snippet": (descs[i] if i < len(descs) else "")[:180],
            "engine": "wiki",
        })
    return out


def web_search(query, engine="auto", limit=10):
    if is_offline():
        raise RuntimeError("offline mode enabled (NVIM_OFFLINE=1); refusing to search web")
    query = (query or "").strip()
    if not query:
        return []
    engines = {
        "google": search_google,
        "bing": search_bing,
        "ddg": search_ddg,
        "wiki": search_wiki,
    }
    order = ["google", "bing"] if engine == "auto" else [engine]
    errors = []
    for name in order:
        fn = engines.get(name)
        if not fn:
            continue
        try:
            rows = fn(query, limit=limit)
            if rows:
                return rows
        except Exception as exc:
            errors.append(f"{name}: {exc}")
    if errors and len(errors) == len(order):
        raise RuntimeError("; ".join(errors))
    return []


def main(argv=None):
    parser = argparse.ArgumentParser(description="Filter HTML into clean GFM Markdown.")
    parser.add_argument("source", nargs="?", default="-", help="HTML file path, URL, or '-' for stdin")
    parser.add_argument("--raw", action="store_true", help="Keep full <body> without boilerplate stripping")
    parser.add_argument("--base-url", default="", help="Base URL for resolving relative links")
    parser.add_argument("--stdlib-only", action="store_true", help="Force stdlib html.parser backend")
    parser.add_argument(
        "--backend",
        choices=("auto", "trafilatura", "bs4", "stdlib"),
        default="auto",
        help="Extraction backend (default: auto = trafilatura -> bs4 -> stdlib)",
    )
    parser.add_argument("--fetch-image", action="store_true", help="Download image URL to cache and print path")
    parser.add_argument("--cookie-file", default="", help="Optional Netscape cookie file for authenticated fetch")
    parser.add_argument("--search", action="store_true", help="Search the web and print JSON results")
    parser.add_argument(
        "--engine",
        choices=("auto", "google", "bing", "ddg", "wiki"),
        default="auto",
        help="Search engine for --search (default: auto = google -> bing)",
    )
    parser.add_argument("--limit", type=int, default=10, help="Max search results for --search")
    args = parser.parse_args(argv)

    source = args.source
    base_url = args.base_url
    try:
        if args.search:
            rows = web_search(source, engine=args.engine, limit=args.limit)
            sys.stdout.write(json.dumps(rows, ensure_ascii=False) + "\n")
            return 0
        if args.fetch_image:
            if not re.match(r"^https?://", source, re.IGNORECASE):
                print("INVALID IMAGE URL: %s" % source, file=sys.stderr)
                return 2
            sys.stdout.write(fetch_image(source, cookie_file=args.cookie_file or None) + "\n")
            return 0
        if source == "-":
            html = sys.stdin.read()
        elif re.match(r"^https?://", source, re.IGNORECASE):
            html, final_url = fetch_url(source, cookie_file=args.cookie_file or None)
            if not base_url:
                base_url = final_url
        else:
            if not os.path.isfile(source):
                print("HTML FILE NOT FOUND: %s" % source, file=sys.stderr)
                return 2
            with open(source, "r", encoding="utf-8", errors="replace") as f:
                html = f.read()
        sys.stdout.write(
            html_to_markdown(
                html,
                raw=args.raw,
                base_url=base_url,
                stdlib_only=args.stdlib_only,
                backend=args.backend,
            )
        )
        return 0
    except Exception as exc:
        print("HTML TO MD ERROR: %s" % exc, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
