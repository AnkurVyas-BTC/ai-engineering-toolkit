#!/bin/bash
# Makes the files for this case in an empty folder.
set -euo pipefail

mkdir -p bin docs lib
cat > README.md <<'TEXT'
# Counter

Counts words. Read [the setup guide](docs/setup.md) first.

```sh
bin/count file.txt
bin/serve
```
TEXT
printf '#!/bin/sh\nwc -w "$1"\n' > bin/count
chmod +x bin/count
echo '# Notes' > docs/notes.md
