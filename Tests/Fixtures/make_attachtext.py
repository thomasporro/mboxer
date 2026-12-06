# Writes Tests/Fixtures/attachtext.mbox (S-074: words inside attachments). Usage: python3 make_attachtext.py attachtext.mbox
import base64, sys

def pdf(text):
    stream = f"BT /F1 18 Tf 72 712 Td ({text}) Tj ET".encode()
    objs = [b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
            b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 5 0 R>>>>/Contents 4 0 R>>",
            b"<</Length %d>>stream\n" % len(stream) + stream + b"\nendstream",
            b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>"]
    out, offs = b"%PDF-1.4\n", []
    for i, o in enumerate(objs, 1):
        offs.append(len(out)); out += b"%d 0 obj\n" % i + o + b"\nendobj\n"
    x = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1) + b"".join(b"%010d 00000 n \n" % o for o in offs)
    return out + b"trailer<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, x)

def msg(n, subject, name, ctype, data):
    b64 = "\n".join(base64.b64encode(data).decode()[i:i + 76] for i in range(0, len(base64.b64encode(data)), 76))
    return (f"From a@example.com Mon Nov {n:02d} 10:00:00 2026\nFrom: Anna Rossi <anna@example.com>\nTo: me@example.com\n"
            f"Subject: {subject}\nDate: Mon, {n:02d} Nov 2026 10:00:00 +0100\nMessage-ID: <at{n}@example.com>\nMIME-Version: 1.0\n"
            f'Content-Type: multipart/mixed; boundary="b"\n\n--b\nContent-Type: text/plain; charset=utf-8\n\nSee the attachment.\n'
            f'--b\nContent-Type: {ctype}; name="{name}"\nContent-Disposition: attachment; filename="{name}"\n'
            f"Content-Transfer-Encoding: base64\n\n{b64}\n--b--\n")

png = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")
msgs = [
    msg(1, "Report", "Q3 report.pdf", "application/pdf", pdf("Quarterly forecast for Lisbon")),
    msg(2, "Notes", "notes.rtf", "application/rtf", rb"{\rtf1\ansi Marble worktop for the kitchen}"),
    msg(3, "List", "list.txt", "text/plain", b"Buy a garden hose\n"),
    msg(4, "Photo", "photo.png", "image/png", png),
    msg(5, "Broken", "broken.pdf", "application/pdf", b"%PDF-1.4 not really a pdf"),
]
open(sys.argv[1], "w").write("\n".join(msgs))
