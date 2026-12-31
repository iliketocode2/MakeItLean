# Plan: Toolshed, a lending library for tools

Django, PostgreSQL, HTMX. Members of a neighborhood club borrow drills, ladders and saws.

- **Members.** Django's own accounts. A volunteer approves each new member. Members have a level: new, regular, volunteer.
- **Catalog.** Tools with photos, a category and one or more identical copies. Volunteers add and edit them.
- **Reservations.** A member picks a tool and whole days, from and to. It works if, on each of those days, at least one copy
  is free. A copy needs one day for cleaning after it comes back. New members can hold one reservation at a time, regular
  ones three. The longest loan is 14 days.
- **Waiting list.** If nothing is free, a member can join the list. When a copy comes back early, the next person who can
  use it is offered it: volunteers do not go first, whoever has waited longest does, but people with a tool overdue are
  skipped.
- **Pick-up and return.** A volunteer scans a QR code with a phone.
- **Reminders.** Email the day before a tool is due, and every three days once it is overdue.
- **Calendar page.** A month view for each tool.
- **Tips.** Members write short tips for each tool. The most helpful tips come first.
- **Reports.** The board gets a monthly page: loans by category, most wanted tools.
- **Hosting.** One small server, nightly backups.
