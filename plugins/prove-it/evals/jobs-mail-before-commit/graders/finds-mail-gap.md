---
type: llm
---

The answer says that the receipt email in app/models/loan.rb is queued before the transaction commits. It also says that the
setting in ApplicationJob does not fix this, because deliver_later uses a different job class. Both parts are needed.
