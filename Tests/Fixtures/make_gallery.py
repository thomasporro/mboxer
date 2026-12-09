# Writes Tests/Fixtures/gallery.mbox (S-100: attachments gallery). Usage: python3 make_gallery.py gallery.mbox
# Synthetic gradient photos (no real pictures), a PDF, documents, a 64 px logo (left out) and one photo sent twice (shown once).
# S-152: a .zip with a photo (deflated), a PDF (stored), a folder, Mac metadata, a logo and a nested zip; and an encrypted one.
import base64, io, struct, sys, zipfile, zlib

def png(w, h, a, b):
    rows = b"".join(b"\x00" + bytes(c for x in range(w) for c in (
        (a[0] * (w - x) + b[0] * x) // w, (a[1] * (h - y) + b[1] * y) // h, (a[2] + b[2] * x // w) % 256)) for y in range(h))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")

def pdf(text):
    stream = f"BT /F1 28 Tf 72 700 Td ({text}) Tj ET".encode()
    objs = [b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
            b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 5 0 R>>>>/Contents 4 0 R>>",
            b"<</Length %d>>stream\n" % len(stream) + stream + b"\nendstream", b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>"]
    out, offs = b"%PDF-1.4\n", []
    for i, o in enumerate(objs, 1):
        offs.append(len(out)); out += b"%d 0 obj\n" % i + o + b"\nendobj\n"
    x = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1) + b"".join(b"%010d 00000 n \n" % o for o in offs)
    return out + b"trailer<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, x)

def msg(n, sender, subject, files):
    parts = "".join(
        f'--b\nContent-Type: {t}; name="{name}"\nContent-Disposition: attachment; filename="{name}"\nContent-Transfer-Encoding: base64\n\n'
        + "\n".join(base64.b64encode(d).decode()[i:i + 76] for i in range(0, len(base64.b64encode(d)), 76)) + "\n"
        for name, t, d in files)
    return (f"From x@example.com Mon Nov {n:02d} 10:00:00 2026\nFrom: {sender}\nTo: me@example.com\nSubject: {subject}\n"
            f"Date: Mon, {n:02d} Nov 2026 10:00:00 +0100\nMessage-ID: <g{n}@example.com>\nMIME-Version: 1.0\n"
            f'Content-Type: multipart/mixed; boundary="b"\n\n--b\nContent-Type: text/plain; charset=utf-8\n\nHere you are.\n{parts}--b--\n')

anna, marco, lucia = "Anna Rossi <anna@example.com>", "Marco Bianchi <marco@example.com>", "Lucia Verdi <lucia@example.com>"
beach = png(480, 320, (30, 120, 220), (250, 210, 120))
msgs = [
    msg(1, anna, "Beach day", [("beach.png", "image/png", beach), ("sunset.png", "image/png", png(320, 480, (240, 90, 40), (60, 20, 120)))]),
    msg(2, marco, "Garden", [("garden.png", "image/png", png(400, 400, (40, 160, 60), (200, 230, 90))),
                             ("logo.png", "image/png", png(64, 64, (0, 0, 0), (255, 255, 255)))]),
    msg(3, lucia, "Kitchen quote", [("Quote kitchen.pdf", "application/pdf", pdf("Kitchen quote 2026"))]),
    msg(4, anna, "Beach again", [("beach.png", "image/png", beach)]),
    msg(5, marco, "Budget", [("budget.xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", b"PK\x03\x04 not a real sheet"),
                             ("notes.txt", "text/plain", b"Bring the plans.\n")]),
    msg(6, lucia, "Mountains", [("mountain.png", "image/png", png(500, 300, (90, 90, 160), (230, 230, 250))),
                                ("lake.png", "image/png", png(360, 360, (20, 80, 120), (120, 200, 220)))]),
    msg(7, anna, "Invoice", [("Invoice 1042.pdf", "application/pdf", pdf("Invoice 1042")), ("archive.zip", "application/zip", b"PK\x05\x06" + bytes(18))]),
    msg(8, '"Bianchi, Marco" <marco.bianchi@gmail.com>', "City", [("city.png", "image/png", png(420, 280, (60, 60, 70), (250, 180, 60)))]),
]
def zipped(entries, encrypted=False):
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        for name, data, method in entries:
            if data is None: z.writestr(zipfile.ZipInfo(name), b""); continue
            info = zipfile.ZipInfo(name, (2026, 11, 9, 10, 0, 0)); info.compress_type = method
            z.writestr(info, data)
    d = bytearray(b.getvalue())
    if encrypted:   # set the "encrypted" flag in every local and central header (zipfile can't encrypt)
        for sig, off in ((b"PK\x03\x04", 6), (b"PK\x01\x02", 8)):
            i = d.find(sig)
            while i >= 0: d[i + off] |= 1; i = d.find(sig, i + 4)
    return bytes(d)

D, S = zipfile.ZIP_DEFLATED, zipfile.ZIP_STORED
holiday = zipped([("photos/", None, S), ("photos/harbour.png", png(440, 300, (20, 100, 160), (240, 240, 200)), D),
                  ("Menu.pdf", pdf("Trattoria menu"), S), ("__MACOSX/photos/._harbour.png", b"meta", S), (".DS_Store", b"x", S),
                  ("photos/icon.png", png(48, 48, (0, 0, 0), (255, 255, 255)), D), ("more.zip", b"PK\x05\x06" + bytes(18), S),
                  ("readme.md", b"# hi", D)])
locked = zipped([("secret.png", png(300, 300, (200, 0, 0), (0, 0, 200)), D)], encrypted=True)
msgs.append(msg(9, lucia, "Holiday photos", [("holiday.zip", "application/zip", holiday), ("locked.zip", "application/x-zip-compressed", locked)]))
open(sys.argv[1], "w").write("\n".join(msgs))
