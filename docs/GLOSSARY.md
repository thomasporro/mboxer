# Glossary

| Term | Means | Not |
| --- | --- | --- |
| Mailbox | One mbox file, or a folder exported from Apple Mail, opened in the app | archive, file, export |
| Message | One email in the mailbox | mail, item, entry |
| Conversation | Messages of one Gmail thread shown as one row | thread, chain |
| Label | A Gmail label (X-Gmail-Labels) or a Thunderbird tag (X-Mozilla-Keys) | folder, tag |
| Open Mailbox… | Choose an .mbox file to read | Import, Load |
| Indexing | The one-time scan of a new mailbox | parsing, loading, importing |
| Message text | The body of a message, searchable once indexed | body, content |
| Search | The query in the toolbar field (Gmail syntax) | filter, find |
| Find | Look for text inside the open message | search |
| Export | Save a message or conversation as a PDF or as email files, or messages as a mailbox file or spreadsheet | Save As, Download, Share |
| PDF | A paged document of messages, laid out for reading and printing | printout, report |
| Email file (.eml) | One message saved exactly as it is in the mailbox; Mail opens it | raw message, source |
| Whole Conversation | Every message of the open conversation | thread, all |
| One Message | A single message chosen from the open conversation | single, item |
| Save Attachments… | Copy attachments to a folder | Download, Extract |
| Load Remote Images | Fetch a message's pictures from the internet | Show Images, Download images |
| Remote images blocked | The note on an email whose pictures come from the internet while Load remote images is off; it opens Settings › Privacy | Images disabled, External content |
| Load Once | Load one email's remote images without changing the setting | Show Images, Allow |
| Quick Look | Preview the selected message or attachment without opening another app | Preview, Peek |
| Unread | A message not marked as read: Gmail's label Unread / Non letti, or the read state Thunderbird and other mail apps write | new |
| Starred | A message with Gmail's star (label Starred / Speciali), or flagged in Thunderbird or another mail app | flagged, favorite |
| Unreadable message | A message whose headers could not be read | failed to parse, corrupt |
| Folder of mailboxes | A folder holding several mailboxes (or several mailboxes opened together); the sidebar lists them under the folder's name | archive, collection, library |
| Welcome window | The window shown when no mailbox is open: Open Mailbox…, Get Your Gmail Archive…, and recent mailboxes (Window › Welcome to Mboxer, ⇧⌘1) | start screen, launcher, splash |
| Open Mailboxes | Every mailbox open in the window at once; the sidebar section lists them, ⌘1…⌘9 switch | tabs, workspaces, projects |
| Close Mailbox | Stop showing one open mailbox; it stays in Recent Mailboxes | Remove, Eject |
| Recent Mailboxes | Mailboxes opened before, newest first | History |
| Person | Someone who sent or received messages in the mailbox: a name and an address; plural People | contact, user |
| Suggestion | A person offered under Search while you type `from:`, `to:` or `@` | autocomplete, completion, hint |
| @name | Search by a person's name only, as sender or recipient; addresses are ignored | mention, handle |
| Source | Where a mailbox came from: Gmail, Apple Mail, Thunderbird or another mail app; shown as "From …" under the window title | type, format, provider, kind |
| Deleted | A message deleted in Thunderbird or another mail app but still in the file; kept out of All Messages | expunged, removed, trash |
| Forwarded email | An email carried inside another as an attachment (message/rfc822), shown as an inset card | attached message, embedded email |
| Invitation | A calendar event sent by email (.ics); also its cancellations and replies | meeting request, invite, event file |
| winmail.dat | Outlook's container for formatting and attached files; the files inside show as attachments | TNEF, Outlook attachment |
| Signed | The sender added a digital signature (S/MIME or PGP); Mboxer shows it but doesn't check it | verified, trusted |
| Encrypted | Only the recipient's key can read the email; Mboxer can't show its text | locked, secure, protected |
| Saved search | A search query (and optional mailbox or label) saved in the sidebar under Saved Searches | smart mailbox, bookmark, filter preset |
| Match | A message that fits the active search, or a highlighted word in the reader body | hit, occurrence |
| Original | A message's headers and text exactly as stored in the mailbox; Show Original opens it in a window | raw source, source, headers |
| Mailbox (.mbox) | Several messages exported as one mailbox file that Mail, Thunderbird and Mboxer open | archive, bundle, backup |
| Spreadsheet (.csv) | The list's messages as rows (date, from, to, subject, labels, attachments, size) for Numbers or Excel | table, report, CSV export |
| Export List | Export every message the list shows (a label, a search, a year) | Export All, Export View |
| Duplicate | The same email in more than one mailbox of a folder; shown once, with every copy's labels | copy, double, dupe |
| Hide Duplicates | Show each duplicated email once (View menu, on by default) | merge, dedupe |
| Attachment text | Words inside PDF, Word, RTF, text and HTML attachments; searchable once prepared | attachment content, contents |
| People | The sidebar page listing every person in the mailbox with message counts | Contacts, Correspondents, Address Book |
| Show Messages | Search all mail for one person's messages, from or to them | Filter, View Mail |
| Settings search | The field at the top of the Settings sidebar; it lists matching settings by page | Filter, Find |
| Settings pages | General, Appearance, Reading, Attachments, Privacy, Storage, Shortcuts, About: one page per area. Privacy holds only what reaches the internet; Storage what Mboxer keeps on this Mac | Preferences, tabs |
| Quick Find | The ⌘K box over the window: open an email, search the mailbox with its words as filters, or ask Apple Intelligence | command palette, Spotlight, ask sheet |
| Ask (conversation) | The question field in a conversation's header; answers from its emails only, citing them | chat, Ask sheet |
| Check senders online | Setting that checks each email's DKIM signature again with the key published now, and reads the DMARC policy | verify online, live check |
| Shortcuts | Settings page listing every keyboard shortcut by menu, searchable; menu shortcuts can be changed there. Help › Keyboard Shortcuts (⌘/) opens it as a cheat sheet | hotkeys, key bindings |
| Scanned document | A PDF whose pages are pictures, with no text layer: its words are found only when Find words in scanned documents is on | scan, image PDF |
| Read every language | Find words in photos in any language and alphabet, not only the Mac's languages and English | detect language, all scripts, OCR languages |
| Attachments (page) | The sidebar page showing every photo and document of the mailbox in a grid, each file once; the kind picker shows All, Photos, Documents or Other | Gallery, Files, Media |
| Document type | What a document is: PDF, Text Document (Word, Pages, OpenDocument, RTF), Spreadsheet (Excel, Numbers, CSV), Presentation (PowerPoint, Keynote) or Plain Text; picked in the Document Type menu beside Documents, or typed in Search as `type:pdf`, `type:document`, `type:spreadsheet`, `type:presentation`, `type:text` | format, file type, extension, kind |
| Statistics (page) | The page, opened from the toolbar or View › Show Statistics, ranking where the mailbox's emails come from and who is in them: Top Senders, You Write To, Domains, Mailing Lists, Mail Apps | Stats, Insights, Analytics, Report |
| Domain | The part of a sender's address after @ (amazon.it); typed in Search as `from:amazon.it` | host, site, company |
| Mailing list | A list or newsletter that sent the email, from its List-Id header; typed in Search as `list:` | newsletter, group, list-id |
| Mail app | The program that wrote the email (Apple Mail, Outlook, Gmail), from X-Mailer or User-Agent | client, mailer, user agent |
