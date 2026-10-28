#!/bin/bash
# 仓库根转发脚本：实际逻辑位于 apps/desktop/run.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$SCRIPT_DIR/apps/desktop/run.sh" "$@"
