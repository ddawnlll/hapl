# Zig Stdlib Scraper Makefile
# Usage:
#   make scrape              # Scrape entire stdlib
#   make scrape FILTER=std.time  # Scrape only std.time
#   make scrape-time         # Shortcut for std.time
#   make scrape-math         # Shortcut for std.math
#   make clean               # Remove output files

.PHONY: scrape scrape-time scrape-math scrape-fs scrape-mem scrape-io scrape-fmt clean build help

# Default filter (empty = scrape everything)
FILTER ?=

help:
	@echo "Zig Stdlib Scraper"
	@echo ""
	@echo "Usage:"
	@echo "  make scrape              Scrape entire stdlib"
	@echo "  make scrape FILTER=std.time   Scrape specific module"
	@echo "  make scrape-time         Scrape std.time"
	@echo "  make scrape-math         Scrape std.math"
	@echo "  make scrape-fs           Scrape std.fs"
	@echo "  make scrape-mem          Scrape std.mem"
	@echo "  make scrape-io           Scrape std.io"
	@echo "  make scrape-fmt          Scrape std.fmt"
	@echo "  make clean               Remove output files"
	@echo "  make build               Build Docker image only"
	@echo ""
	@echo "Examples:"
	@echo "  make scrape FILTER=std.time,std.math"
	@echo "  make scrape-time"

# Main scrape target
scrape:
	FILTER="$(FILTER)" docker compose up --build

# Build image only
build:
	docker compose build

# Module shortcuts
scrape-time:
	FILTER=std.time docker compose up --build

scrape-math:
	FILTER=std.math docker compose up --build

scrape-fs:
	FILTER=std.fs docker compose up --build

scrape-mem:
	FILTER=std.mem docker compose up --build

scrape-io:
	FILTER=std.io docker compose up --build

scrape-fmt:
	FILTER=std.fmt docker compose up --build

scrape-crypto:
	FILTER=std.crypto docker compose up --build

scrape-json:
	FILTER=std.json docker compose up --build

scrape-http:
	FILTER=std.http docker compose up --build

# Clean output files
clean:
	rm -f output/bindings_*.json output/debug_latest.json
	@echo "Cleaned output files"

# List output files
list:
	@ls -la output/bindings_*.json 2>/dev/null || echo "No output files found"
