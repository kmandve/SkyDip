"""Synthetic email only. No mailbox, disk resources or network."""
from email.message import EmailMessage
import socket

import pytest

from skydive_agent.skydip.mail import parse_message
from skydive_agent.skydip.workflows import WorkflowError


def _message(body, subtype="plain", charset="utf-8", cte=None):
    msg = EmailMessage()
    msg["From"] = "Ada Example <ada@example.invalid>"
    msg["Subject"] = "Meeting – Thursday"
    msg.set_content(body, subtype=subtype, charset=charset, cte=cte)
    return msg


def test_plain_text_preserves_query_fragment_and_balanced_parentheses():
    url = "https://example.invalid/wiki/Item_(project)?start=3&limit=4#updates"
    second = "http://docs.example.invalid:8080/calendar?day=3&note=hello%20there"
    raw = _message(f"   See ({url}).\n\n Another <{second}>, please.\n {url}!", cte="quoted-printable")
    result = parse_message(raw.as_bytes())
    assert result["sender"] == "Ada Example <ada@example.invalid>"
    assert result["subject"] == "Meeting – Thursday"
    assert result["body"].startswith(f"See ({url}).\nAnother")
    assert result["links"] == [{"label": u, "url": u} for u in (url, second)]


def test_decodes_rfc2047_sender_subject_and_latin_body():
    raw = _message("Résumé enregistré", charset="iso-8859-1", cte="base64")
    raw.replace_header("From", "Noël <noel@example.invalid>")
    raw.replace_header("Subject", "Réunion ☕")
    assert parse_message(raw.as_bytes()) == {
        "sender": "Noël <noel@example.invalid>", "subject": "Réunion ☕",
        "body": "Résumé enregistré", "links": [],
    }


def test_anchor_label_is_not_authority_for_its_destination(monkeypatch):
    def offline(*args, **kwargs):
        pytest.fail("Email parsing should not access the network")

    monkeypatch.setattr(socket, "getaddrinfo", offline)
    monkeypatch.setattr(socket, "create_connection", offline)
    html = """
    <html><head><base href="https://base.invalid/"><title>Invisible</title></head>
    <body><p>Look at <a href="https://actual.invalid/?a=1&amp;b=2">https://different.invalid/</a>.</p>
    <a href="http://two.invalid/"><span>Event</span> <b>details</b></a>
    <a href="https://graphic.invalid/"><img src="https://pixel.invalid/1" alt="Register"></a>
    <p>Plain https://three.invalid/?x=one&amp;y=two.</p></body></html>
    """
    result = parse_message(_message(html, "html", cte="base64").as_bytes())
    assert "Look at https://different.invalid/." in result["body"]
    assert "Invisible" not in result["body"]
    assert result["links"] == [
        {"label": "https://different.invalid/", "url": "https://actual.invalid/?a=1&b=2"},
        {"label": "Event details", "url": "http://two.invalid/"},
        {"label": "Register", "url": "https://graphic.invalid/"},
        {"label": "https://three.invalid/?x=one&y=two", "url": "https://three.invalid/?x=one&y=two"},
    ]


def test_prefer_plain_body_and_html_names_for_multipart_alternative():
    msg = _message("Plain summary. https://one.invalid/\n")
    msg.add_alternative('<div>Duplicate summary <a href="https://one.invalid/">Agenda</a>'
                        ' <a href="https://two.invalid/">RSVP</a></div>', subtype="html")
    msg.add_attachment(b"Only in attachment https://attachment.invalid/", maintype="text", subtype="plain",
                       filename="notes.txt")
    msg.add_attachment(_message("Forwarded message https://forward.invalid/"))
    assert parse_message(msg.as_bytes()) == {
        "sender": "Ada Example <ada@example.invalid>", "subject": "Meeting – Thursday",
        "body": "Plain summary. https://one.invalid/",
        "links": [{"label": "Agenda", "url": "https://one.invalid/"},
                  {"label": "RSVP", "url": "https://two.invalid/"}],
    }


def test_nested_related_root_and_inline_files():
    msg = _message("Not the root https://bad.invalid/")
    msg.make_related()
    msg.add_related("<a href='https://root.invalid/'>Root</a>", subtype="html", cid="<root>")
    msg.set_param("start", "<root>")
    msg.make_mixed()
    msg.add_attachment("Notes https://notes.invalid/", filename="notes.txt", disposition="inline")
    result = parse_message(msg.as_bytes())
    assert result["links"] == [{"label": "Root", "url": "https://root.invalid/"}]
    assert result["body"] == "Root"


@pytest.mark.parametrize("markup", [
    '<script>location.href="https://bad.invalid/";</script>',
    '<style>.test { background: url(https://bad.invalid/) }</style>',
    '<!-- https://bad.invalid/ -->',
    '<div style="display: none !important"><a href="https://bad.invalid/">bad</a></div>',
    '<div style="COLOR: RED; Visibility : hidden"><span>https://bad.invalid/</span></div>',
    '<div hidden="hidden">https://bad.invalid/</div>',
    '<a aria-hidden="true" href="https://bad.invalid/">bad</a>',
    '<section inert><strong>https://bad.invalid/</strong></section>',
    '<p style="mso-hide:all">https://bad.invalid/</p>',
    '<span class="preheader">https://bad.invalid/</span>',
    '<span style="font-size:0px;">https://bad.invalid/</span>',
    '<noscript><a href="https://bad.invalid/">bad</a></noscript>',
    '<iframe src="https://bad.invalid/">https://bad.invalid/</iframe>',
    '<svg><text>https://bad.invalid/</text></svg>',
    '<img src="https://bad.invalid/">',
    '<meta http-equiv="refresh" content="0;url=https://bad.invalid/">',
])
def test_hidden_and_active_content_never_becomes_a_link(markup):
    result = parse_message(_message(f"<p>Hello</p>{markup}<p>Again</p>", "html").as_bytes())
    assert result["body"] == "Hello\nAgain"
    assert result["links"] == []


@pytest.mark.parametrize("url", [
    "javascript:alert(1)", "data:text/html,foo", "file:///tmp/note", "mailto:name@example.invalid",
    "//example.invalid", "/path", "#inside", "https://", "https://host.invalid:65536/",
    "https://host.invalid:bad/", "https://user:password@host.invalid/", "https://one.invalid two.invalid/",
    "https://example.invalid/\\stuff", "https://[invalid/", "https://host.invalid/\u202e",
    "https://bad.invalid/" + "x" * 4100,
])
def test_non_web_and_malformed_targets_are_inert(url):
    html = f'<a href="{url}">https://safe-looking.invalid/</a>'
    result = parse_message(_message(html, "html").as_bytes())
    assert result["links"] == []
    assert result["body"] == "https://safe-looking.invalid/"


def test_caps_text_and_sanitizes_controls():
    msg = _message("Visible\u202e\x00text\n" + "A" * 16000 + " https://late.invalid/")
    result = parse_message(msg.as_bytes())
    assert result["body"].startswith("Visibletext\n")
    assert result["body"].endswith("…") and len(result["body"]) == 12000
    assert result["links"] == [{"label": "https://late.invalid/", "url": "https://late.invalid/"}]


def test_reject_ambiguous_or_truncated_anchor():
    for html in ('<a href="https://one.invalid" href="https://two.invalid">ambiguous</a>',
                 '<a href="https://one.invalid">unclosed'):
        with pytest.raises(WorkflowError):
            parse_message(_message(html, "html").as_bytes())


@pytest.mark.parametrize("raw", [
    b"", b"no message headers here", b"x" * (2 * 1024 * 1024 + 1), None,
    b"Subject: " + b"x" * 5000 + b"\n\nHello", b"Subject: X\nSubject: Y\n\nBody",
    b"Content-Type: multipart/mixed\n\nHello",
    b"Content-Type: text/plain; charset=unknown.invalid\n\nHello",
    b"Content-Transfer-Encoding: base64\n\n%%%%",
    b"Subject: Hello\n\n   ",
    b"Content-Type: application/pdf\n\nhttps://not-a-body.invalid/",
    b"Content-Disposition: attachment\n\nAttachment only.",
    b"Content-Type: text/plain\nContent-Type: text/html\n\nBody",
    b"Content-Type: text/html\n\n" + b"<div>" * 65 + b"deep" + b"</div>" * 65,
    b"Content-Type: text/plain\n\n" + b"\n".join(f"https://{i}.invalid/".encode() for i in range(65)),
])
def test_invalid_or_unsupported_messages(raw):
    with pytest.raises(WorkflowError):
        parse_message(raw)


def test_mime_depth_limit_is_applied_even_for_forwarded_messages():
    raw = b"Content-Type: message/rfc822\n\n" * 20 + b"Subject: Test\n\nToo deep"
    with pytest.raises(WorkflowError, match="nesting"):
        parse_message(raw)


def test_mime_part_limit_is_applied_before_decoding():
    raw = (b"Content-Type: multipart/mixed; boundary=x\n\n"
           + b"--x\nContent-Type: text/plain\n\nItem\n" * 100 + b"--x--")
    with pytest.raises(WorkflowError, match="Too many MIME parts"):
        parse_message(raw)


def test_reject_nontext_codec():
    with pytest.raises(WorkflowError):
        parse_message(b"Content-Type: text/plain; charset=unicode_escape\n\nhttps\\x3a//example.invalid/")


def test_reject_invalid_dns_and_percent_escapes():
    result = parse_message(_message("https://bad..invalid/ https://domain.invalid/a%ZZ https://good.invalid/%20").as_bytes())
    assert [link["url"] for link in result["links"]] == ["https://good.invalid/%20"]


def test_service_only_accepts_message_bytes(tmp_path):
    import asyncio
    import base64

    from skydive_agent.skydip.server import Invalid, Session

    async def check():
        session = Session(tmp_path / "unused.sqlite3")
        encoded = base64.b64encode(_message("Meeting https://example.invalid/").as_bytes()).decode()
        data = await session.handle("mail.inspect", {"message": encoded})
        assert data["links"][0]["url"] == "https://example.invalid/"
        for payload in ({"path": "message.eml"}, {"message": encoded, "url": "https://example.invalid/"},
                        {"message": "%bad"}, {"message": "YXNk"}):
            with pytest.raises(Invalid):
                await session.handle("mail.inspect", payload)
        assert session.provider is None
        await session.close()

    asyncio.run(check())
    assert not list(tmp_path.iterdir())
