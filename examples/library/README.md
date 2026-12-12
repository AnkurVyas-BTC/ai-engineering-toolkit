# Library

Start with [the setup guide](docs/setup.md), or read [how loans work](#how-loans-work) and [the limits](#limits).

```sh
bin/import books.csv   # loads the books
bin/serve
```

Add `config/initializers/mail.rb` to your own app.

## How loans work

The rules are in `app/models/loan.rb`. Reminders are sent by `app/jobs/reminder_job.rb`.
