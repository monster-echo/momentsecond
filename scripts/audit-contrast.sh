#!/bin/bash
# Run the reusable WCAG 2.2 contrast gate against this app's semantic token pairs.
set -euo pipefail
PROJ="$(cd "$(dirname "$0")/.." && pwd)"
SKILL="${APP_RELEASE_AUDIT_SKILL:-$HOME/.agents/skills/app-release-audit-skill/scripts/contrast_audit.py}"
if [ ! -f "$SKILL" ]; then
  echo "Contrast skill not found at $SKILL" >&2
  exit 2
fi
python3 "$SKILL" "$PROJ" --config "$PROJ/contrast-audit.json" --out "$PROJ/audit" "$@"
