# Writes Tests/Fixtures/charsets.mbox (S-069: subjects, names and attachment names in many charsets).
# Usage: python3 make_charsets.py charsets.mbox
import base64, sys
def b64w(s, cs): return f"=?{cs}?B?{base64.b64encode(s.encode(cs)).decode()}?="
def qw(s, cs): return f"=?{cs}?Q?" + "".join(c if c.isascii() and c.isalnum() else ("_" if c == " " else "".join(f"={b:02X}" for b in c.encode(cs))) for c in s) + "?="
def pct(s): return "".join(f"%{b:02X}" for b in s.encode("utf-8"))

# One UTF-8 subject split across two encoded words in the middle of "日" (3 bytes: 2 + 1).
jp = "Résumé für Zoë – 日本語".encode()
cut = jp.index("日".encode()) + 2
split = f"=?UTF-8?B?{base64.b64encode(jp[:cut]).decode()}?=\n =?UTF-8?B?{base64.b64encode(jp[cut:]).decode()}?="

def msg(n, frm, subject, body=b"Hello.\n", ctype="text/plain; charset=utf-8", att=None, extra=""):
    head = (f"From sender@example.com Mon Nov {n:02d} 10:00:00 2026\nFrom: {frm}\nTo: Anna Rossi <anna@example.com>\n"
            f"Subject: {subject}\nDate: Mon, {n:02d} Nov 2026 10:00:00 +0100\nMessage-ID: <cs{n}@example.com>\n{extra}MIME-Version: 1.0\n")
    if att is None:
        return head.encode() + f"Content-Type: {ctype}\n\n".encode() + body + b"\n"
    params, data = att
    return (head + f'Content-Type: multipart/mixed; boundary="b"\n\n--b\nContent-Type: {ctype}\n\n').encode() + body + (
        f"\n--b\nContent-Type: application/octet-stream{params}\nContent-Transfer-Encoding: base64\n\n"
        f"{base64.b64encode(data).decode()}\n--b--\n").encode()

msgs = [
    msg(1, f"{qw('Zoë Müller', 'UTF-8')} <zoe@example.de>", split),
    msg(2, f"{qw('José García', 'ISO-8859-1')} <jose@example.es>", qw("Café crème", "ISO-8859-1"),
        att=(f"; name=\"x.pdf\"\nContent-Disposition: attachment; filename*=UTF-8''{pct('文件.pdf')}", b"%PDF-1.4\n")),
    msg(3, f"{b64w('王喆', 'GBK').replace('GBK', 'GB2312')} <wang@example.cn>", b64w("会议纪要", "GB2312"),
        body="王喆：会议纪要见附件。\n".encode("gbk"), ctype="text/plain; charset=gb2312",
        att=(f";\n name*0*=UTF-8''{pct('会')};\n name*1*={pct('议.txt')}", "纪要".encode())),
    msg(4, f"{b64w('山田 太郎', 'Shift_JIS')} <yamada@example.jp>", b64w("お知らせ", "Shift_JIS"),
        body="お知らせです。\n".encode("shift_jis"), ctype="text/plain; charset=Shift_JIS",
        att=(f'; name="{b64w("請求書.pdf", "UTF-8")}"', b"%PDF-1.4\n")),
    msg(5, "Íñigo Ñúñez <inigo@example.es>", "Ñandú añejo, sin codificar"),
    msg(6, "Bob <bob@example.com>", "=?x-unknown?Q?caf=E9_noir?=", body="Prix: 3 € café\n".encode("cp1252"),
        ctype='text/plain; charset="x-unknown"'),
    msg(7, "=?iso-8859-1?Q?=93Quoted=94_Sender?= <q@example.com>", "=?iso-8859-1?Q?Don=92t_panic?=",
        body="It\x92s fine \x96 really.\n".encode("latin-1"), ctype="text/plain; charset=iso-8859-1"),
]
# Message 5 has raw 8-bit UTF-8 headers (RFC 6532); write them as bytes.
open(sys.argv[1], "wb").write(b"\n".join(msgs))
