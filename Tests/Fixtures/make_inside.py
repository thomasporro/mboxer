# Writes Tests/Fixtures/inside.mbox (M6: forward, invitation, winmail.dat, signed, encrypted). Usage: python3 make_inside.py inside.mbox
import base64, struct, sys
def b64(b): return "\n".join(base64.b64encode(b).decode()[i:i+76] for i in range(0, len(base64.b64encode(b)), 76))
def attr(level, aid, data):
    return struct.pack("<BII", level, aid, len(data)) + data + struct.pack("<H", sum(data) & 0xFFFF)
def tnef(files):
    out = struct.pack("<IH", 0x223E9F78, 0x0001)
    out += attr(1, 0x00089006, struct.pack("<I", 0x00010000))            # attTnefVersion
    for short, long_, data in files:
        out += attr(2, 0x00069002, bytes(14))                             # attAttachRendData: a new attachment
        out += attr(2, 0x00018010, short.encode() + b"\0")                # attAttachTitle (8.3 name)
        out += attr(2, 0x0006800F, data)                                  # attAttachData
        name = long_.encode() + b"\0"
        pad = (4 - len(name) % 4) % 4
        props = struct.pack("<I", 1) + struct.pack("<HH", 0x001E, 0x3707) + struct.pack("<II", 1, len(name)) + name + bytes(pad)
        out += attr(2, 0x00069005, props)                                 # attAttachment: PR_ATTACH_LONG_FILENAME
    return out
pdf = b"%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n"
inner = f"""From: Luca Bianchi <luca@example.net>
To: Anna Rossi <anna@example.com>
Cc: Sara Verdi <sara@example.org>
Subject: Kitchen quote, final version
Date: Mon, 30 Nov 2026 17:20:00 +0100
Message-ID: <fw-inner@example.net>
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="inner"

--inner
Content-Type: text/plain; charset=utf-8

Hi Anna,
here is the final quote for the kitchen, with the new worktop.

Luca
--inner
Content-Type: application/pdf; name="Quote 2026-11.pdf"
Content-Disposition: attachment; filename="Quote 2026-11.pdf"
Content-Transfer-Encoding: base64

{b64(pdf)}
--inner--
"""
ics = """BEGIN:VCALENDAR
PRODID:-//Example//Calendar//EN
VERSION:2.0
METHOD:REQUEST
BEGIN:VTIMEZONE
TZID:Europe/Rome
END:VTIMEZONE
BEGIN:VEVENT
UID:kitchen-measure-1@example.com
SUMMARY:Kitchen measurements
DTSTART;TZID=Europe/Rome:20261209T090000
DTEND;TZID=Europe/Rome:20261209T100000
LOCATION:Via Roma 12\\, Milano
ORGANIZER;CN=Anna Rossi:mailto:anna@example.com
ATTENDEE;CN=Me;PARTSTAT=NEEDS-ACTION:mailto:me@example.com
DESCRIPTION:Bring the floor plan.\\nThe builder joins at 9:30.
END:VEVENT
END:VCALENDAR
"""
win = tnef([("BUDGET~1.XLS", "Budget kitchen 2027.xlsx", b"PK\x03\x04 fake spreadsheet bytes"),
            ("FLOORP~1.TXT", "Floor plan notes.txt", b"Wall A: 3.20 m\nWall B: 2.75 m\n")])
win_empty = tnef([])
sig = b"0\x82\x01\x00 fake pkcs7 signature"
enc = b"0\x82\x02\x00 fake pkcs7 enveloped data " * 4
msgs = [
f"""From luca@example.net Mon Nov 30 18:00:00 2026
From: Anna Rossi <anna@example.com>
To: Me <me@example.com>
Subject: Fwd: Kitchen quote, final version
Date: Mon, 30 Nov 2026 18:00:00 +0100
Message-ID: <fw-outer@example.com>
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="outer"

--outer
Content-Type: text/plain; charset=utf-8

See Luca's final quote below. Shall we go ahead?

Anna
--outer
Content-Type: message/rfc822
Content-Disposition: attachment

{inner}
--outer--
""",
f"""From anna@example.com Tue Dec 01 08:30:00 2026
From: Anna Rossi <anna@example.com>
To: Me <me@example.com>
Subject: Invitation: Kitchen measurements, Wed 9 Dec 2026 09:00
Date: Tue, 01 Dec 2026 08:30:00 +0100
Message-ID: <inv@example.com>
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="mix"

--mix
Content-Type: multipart/alternative; boundary="alt"

--alt
Content-Type: text/plain; charset=utf-8

You have been invited to Kitchen measurements.
--alt
Content-Type: text/calendar; charset=utf-8; method=REQUEST

{ics}
--alt--
--mix
Content-Type: application/ics; name="invite.ics"
Content-Disposition: attachment; filename="invite.ics"
Content-Transfer-Encoding: base64

{b64(ics.encode())}
--mix--
""",
f"""From marco@builder.example Wed Dec 02 10:15:00 2026
From: Marco Neri <marco@builder.example>
To: Me <me@example.com>
Subject: Budget and floor plan
Date: Wed, 02 Dec 2026 10:15:00 +0100
Message-ID: <tnef@builder.example>
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="tn"

--tn
Content-Type: text/plain; charset=us-ascii

Please find the budget and my notes attached.

Marco
--tn
Content-Type: application/ms-tnef; name="winmail.dat"
Content-Disposition: attachment; filename="winmail.dat"
Content-Transfer-Encoding: base64

{b64(win)}
--tn--
""",
f"""From marco@builder.example Wed Dec 02 11:00:00 2026
From: Marco Neri <marco@builder.example>
To: Me <me@example.com>
Subject: Outlook formatting only
Date: Wed, 02 Dec 2026 11:00:00 +0100
Message-ID: <tnef-empty@builder.example>
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="tne"

--tne
Content-Type: text/plain; charset=us-ascii

Just a quick note sent in Outlook Rich Text with no files attached.

Marco
--tne
Content-Type: application/ms-tnef; name="winmail.dat"
Content-Disposition: attachment; filename="winmail.dat"
Content-Transfer-Encoding: base64

{b64(win_empty)}
--tne--
""",
f"""From sara@example.org Thu Dec 03 12:00:00 2026
From: Sara Verdi <sara@example.org>
To: Me <me@example.com>
Subject: Signed: contract for the kitchen
Date: Thu, 03 Dec 2026 12:00:00 +0100
Message-ID: <signed@example.org>
MIME-Version: 1.0
Content-Type: multipart/signed; protocol="application/pkcs7-signature"; micalg=sha-256; boundary="sig"

--sig
Content-Type: text/plain; charset=utf-8

The contract is approved. This email is signed.

Sara
--sig
Content-Type: application/pkcs7-signature; name="smime.p7s"
Content-Disposition: attachment; filename="smime.p7s"
Content-Transfer-Encoding: base64

{b64(sig)}
--sig--
""",
f"""From bank@example.bank Fri Dec 04 09:00:00 2026
From: Example Bank <bank@example.bank>
To: Me <me@example.com>
Subject: Your statement (encrypted)
Date: Fri, 04 Dec 2026 09:00:00 +0100
Message-ID: <enc@example.bank>
MIME-Version: 1.0
Content-Type: application/pkcs7-mime; smime-type=enveloped-data; name="smime.p7m"
Content-Disposition: attachment; filename="smime.p7m"
Content-Transfer-Encoding: base64

{b64(enc)}
""",
]
open(sys.argv[1], "w").write("\n".join(msgs))
