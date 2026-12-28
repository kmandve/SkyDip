"""Read an explicitly supplied RFC 5322 message in memory. Never resolve URLs."""
from __future__ import annotations

import codecs
import re
import unicodedata
from email import policy
from email.errors import MessageError
from email.message import EmailMessage
from email.parser import BytesParser
from html.parser import HTMLParser
from urllib.parse import urlsplit

from .workflows import WorkflowError


_MAX_BODY = 12_000
_MAX_URL = 4096
_MAX_LINKS = 64
_BARE = re.compile(r"""(?<![\w/])https?://[^\s<>"“”‘’]+""", re.I)
_INVISIBLE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]")
_VOID = set("area base br col embed hr img input link meta param source track wbr".split())
_BLOCK = set("address article aside blockquote br div footer h1 h2 h3 h4 h5 h6 header hr li p pre section table td th tr".split())
_SKIP = set("head title script style noscript template iframe object svg math canvas audio video textarea".split())
_HIDDEN = re.compile(
    r"(?:^|;)(?:display:none|visibility:(?:hidden|collapse)|mso-hide:all|"
    r"(?:font-size|opacity|max-height):0+(?:\.0+)?(?:px|em|rem|%)?)(?:!important)?(?:;|$)"
)


def _line(text: str) -> str:
    return " ".join(_INVISIBLE.sub("", text).split())


def _url(raw: str) -> str | None:
    url = raw.strip()
    if not 1 <= len(url.encode("utf-8")) <= _MAX_URL or any(
        char in '<>"\\' or char.isspace() or unicodedata.category(char).startswith("C") for char in url
    ):
        return None
    try:
        parts = urlsplit(url)
        if (parts.scheme not in ("http", "https") or not parts.hostname or parts.username is not None
                or parts.port == 0 or "%" in parts.hostname or parts.netloc.endswith(":")):
            return None
        if ":" not in parts.hostname:
            domain = parts.hostname.encode("idna").decode("ascii").removesuffix(".")
            if len(domain) > 253 or any(not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label, re.I)
                                        for label in domain.split(".")):
                return None
        if re.search(r"%(?![0-9A-Fa-f]{2})", url):
            return None
        return url
    except ValueError:
        return None


class _Links:
    def __init__(self):
        self.entries: dict[str, str] = {}

    def add(self, url, label=""):
        address = _url(url)
        if not address:
            return
        if address not in self.entries and len(self.entries) >= _MAX_LINKS:
            raise WorkflowError("Choose a message with at most 64 distinct web links.")
        if address not in self.entries or self.entries[address] == address:
            self.entries[address] = _line(label)[:240] or address

    def bare(self, text):
        for match in _BARE.finditer(text):
            token = match[0]
            if len(token) > _MAX_URL + 16:
                continue
            # Keep balanced parentheses in paths and query strings, while
            # dropping punctuation added by the surrounding sentence.
            unmatched = {end: token.count(end) - token.count(start)
                         for start, end in ("()", "[]", "{}")}
            end = len(token)
            while end:
                char = token[end - 1]
                if unmatched.get(char, 0) > 0:
                    unmatched[char] -= 1
                elif char not in ".,;:!?'…。，":
                    break
                end -= 1
            self.add(token[:end])


def _hidden(tag, attrs):
    if tag in _SKIP or "hidden" in attrs or "inert" in attrs or attrs.get("aria-hidden", "").strip().lower() == "true":
        return True
    if set(attrs.get("class", "").lower().split()) & {"hidden", "visually-hidden", "sr-only", "preheader"}:
        return True
    css = "".join(attrs.get("style", "").lower().split())
    return bool(_HIDDEN.search(css))


class _VisibleHTML(HTMLParser):
    """Extract text and visible anchors only. An anchor's label is never its target."""

    def __init__(self, links):
        super().__init__(convert_charrefs=True)
        self.links = links
        self.stack = []
        self.text = []
        self.anchor = None
        self.count = 0

    def handle_starttag(self, tag, attrs):
        self.count += 1
        if self.count > 12_000 or len(self.stack) >= 64 or len(attrs) > 128:
            raise WorkflowError("Message HTML is too complex.")
        fields = {name: value or "" for name, value in attrs}
        hidden = (self.stack and self.stack[-1][1]) or _hidden(tag, fields)
        if tag not in _VOID:
            self.stack.append((tag, hidden))
        if hidden:
            return
        if tag in _BLOCK:
            self.text.append("\n")
        if tag == "a":
            if self.anchor or sum(name == "href" for name, _ in attrs) > 1:
                raise WorkflowError("A message link has ambiguous markup.")
            self.anchor = (fields.get("href", ""), fields.get("aria-label") or fields.get("title", ""), len(self.text))
        if tag == "img" and fields.get("alt"):
            self.text.append(fields["alt"])

    def handle_endtag(self, tag):
        for i in reversed(range(len(self.stack))):
            if self.stack[i][0] == tag:
                for closed, hidden in reversed(self.stack[i:]):
                    if hidden:
                        continue
                    if closed == "a" and self.anchor:
                        url, fallback, start = self.anchor
                        label = _line("".join(self.text[start:])) or fallback
                        if label:
                            self.links.add(url, label)
                        self.anchor = None
                    if closed in _BLOCK:
                        self.text.append("\n")
                del self.stack[i:]
                break

    def handle_data(self, data):
        if self.stack and self.stack[-1][1]:
            return
        self.text.append(data)
        if self.anchor is None:
            self.links.bare(data)

    def visible(self, html: str) -> str:
        if len(html) > 1 << 20:
            raise WorkflowError("Choose a message with a smaller HTML body.")
        self.feed(html)
        self.close()
        if self.anchor:
            raise WorkflowError("A message link is incomplete.")
        return "".join(self.text)


class _Part(EmailMessage):
    """Bound MIME complexity during parsing, including skipped attachments."""
    depth = 0
    header_size = 0

    def attach(self, payload):
        if self.depth >= 12:
            raise WorkflowError("Message MIME nesting is too deep.")
        payload.depth = self.depth + 1
        super().attach(payload)

    def set_raw(self, name, value):
        self.header_size += len(name) + len(value)
        if self.header_size > 65536 or len(value) > 16384 or len(self) >= 256:
            raise WorkflowError("Message headers are too large.")
        if name.lower() in {"from", "subject", "content-type", "content-disposition", "content-transfer-encoding"}:
            if name in self or len(value) > 4096:
                raise WorkflowError("Message headers are ambiguous or too long.")
        super().set_raw(name, value)


def _body(part: EmailMessage, links: _Links) -> str:
    if part.get_content_disposition() == "attachment" or part.get_filename() is not None:
        return ""
    if part.defects:
        raise WorkflowError("The message has invalid MIME boundaries or headers.")
    kind = part.get_content_type()
    if kind.startswith("multipart/"):
        children = list(part.iter_parts())
        if kind == "multipart/related":
            # Only the root part is body content. Siblings are embedded resources.
            root = part.get_param("start")
            if root:
                children = [p for p in children if p.get("Content-ID") == root]
            return _body(children[0], links) if children else ""
        if kind == "multipart/alternative":
            # Keep only one rendering, but recover real hrefs from the HTML.
            options = [(p.get_content_type(), _body(p, links)) for p in children]
            return next((text for typ, text in options if typ == "text/plain" and text.strip()),
                        next((text for _, text in reversed(options) if text.strip()), ""))
        return "\n".join(_body(child, links) for child in children)
    if kind not in ("text/html", "text/plain"):
        return ""
    encoding = str(part.get("Content-Transfer-Encoding", "7bit")).strip().lower()
    if encoding not in ("7bit", "8bit", "binary", "quoted-printable", "base64"):
        raise WorkflowError("Unsupported email transfer encoding.")
    payload = part.get_payload(decode=True)
    if part.defects or not isinstance(payload, bytes):
        raise WorkflowError("The message text encoding is invalid.")
    # Treat the untrusted charset as a text encoding, never an arbitrary Python
    # transform (for example, unicode_escape could synthesize a different URL).
    codec = codecs.lookup(part.get_content_charset() or "utf-8").name
    if not re.fullmatch(r"ascii|utf-(?:8(?:-sig)?|16(?:-[bl]e)?)|iso8859-[0-9]+|cp[0-9]+|"
                        r"big5(?:hkscs)?|gb(?:2312|18030|k)|shift_jis|euc_(?:jp|kr)|iso2022_jp|koi8-[ru]|mac-roman",
                        codec):
        raise WorkflowError("Unsupported email character set.")
    text = payload.decode(codec, errors="strict")
    if kind == "text/html":
        return _VisibleHTML(links).visible(text)
    links.bare(text)
    return text


def parse_message(raw: bytes) -> dict:
    """Return decoded sender, subject, bounded plain text and distinct HTTP(S) destinations."""
    if not isinstance(raw, bytes) or not 0 < len(raw) <= 2 << 20:
        raise WorkflowError("Choose an .eml message up to 2 MiB.")
    parts = 0

    def new_part(**kwargs):
        nonlocal parts
        parts += 1
        if parts > 96:
            raise WorkflowError("Too many MIME parts in this message.")
        return _Part(**kwargs)

    try:
        message = BytesParser(policy=policy.default.clone(message_factory=new_part)).parsebytes(raw)
        if not len(message):
            raise WorkflowError("Choose a message with email headers.")
        sender = _line(str(message.get("From", "")))
        subject = _line(str(message.get("Subject", "")))
        links = _Links()
        body = _body(message, links)
        body = "\n".join(line for line in map(_line, body.splitlines()) if line)
        if not body:
            raise WorkflowError("No readable message body was found.")
        if len(body) > _MAX_BODY:
            body = body[:_MAX_BODY - 1].rstrip() + "…"
        return {"sender": sender, "subject": subject, "body": body,
                "links": [{"label": label, "url": url} for url, label in links.entries.items()]}
    except WorkflowError:
        raise
    except (MessageError, ValueError, TypeError, LookupError, RecursionError,
            AssertionError, AttributeError, OverflowError):
        raise WorkflowError("Could not decode this email. Check the file and text encoding.") from None
