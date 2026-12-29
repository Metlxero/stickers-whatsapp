#!/bin/bash
# Doble clic para abrir la página. Cierra esta ventana para apagarla.
cd "$(dirname "$0")" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
exec python3 web.py
