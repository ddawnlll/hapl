#!/usr/bin/env python3
"""
Zig Standard Library Documentation Scraper

Scrapes the Zig stdlib documentation SPA to extract all public function bindings.
Outputs JSON with zig_path, params, return_type, and doc for each function.

Features:
- Progress bar with ETA
- Incremental JSON file saves (low RAM usage)
- Live output of newly discovered functions
- Real-time JSON debug output
- Proper namespace vs function detection
- Module filter for testing (e.g., only scrape std.time)

Usage:
  # Scrape everything:
  docker compose up --build

  # Scrape only std.time:
  FILTER="std.time" docker compose up --build

  # Scrape multiple modules:
  FILTER="std.time,std.math" docker compose up --build

Target: https://ziglang.org/documentation/master/std/

DOM IDs used:
  - #status       : Loading indicator (hidden when ready)
  - #hdrName      : Page header (visible when ready)
  - #tldDocs      : Top-level documentation text
  - #sectFns      : Functions section container
  - #listFns      : Function list <dl> element
  - #fnProtoCode  : Full function prototype on function pages
  - #fnProto      : Function prototype container (visible on function pages)
  - #sectTypes    : Types section (visible on namespace/struct pages)
  - #sectNamespaces : Namespaces section (visible on namespace pages)
  - #listNamespaces, #listTypes, #listErrSets, #listValues, #listGlobalVars
                  : Navigation lists for BFS crawling
"""

import json
import os
import re
import time
import sys
from collections import deque
from datetime import datetime, timedelta
from typing import Optional
from playwright.sync_api import sync_playwright, Page, TimeoutError as PlaywrightTimeout

# Configuration
BASE_URL = "https://ziglang.org/documentation/master/std/"
OUTPUT_DIR = "/app/output"
DEBUG_PATH = "/app/output/debug_latest.json"  # Real-time debug output
NAVIGATION_DELAY = 0.05  # seconds between navigations
RENDER_TIMEOUT = 10000  # ms to wait for page render
MAX_RETRIES = 3
SAVE_INTERVAL = 25  # Save JSON every N new functions

# Generate timestamped output filename
RUN_TIMESTAMP = datetime.now().strftime("%Y-%m-%d_%H%M%S")
OUTPUT_PATH = f"{OUTPUT_DIR}/bindings_{RUN_TIMESTAMP}.json"

# Module filter - set via FILTER env var (comma-separated)
# e.g., FILTER="std.time,std.math" to only scrape those modules
FILTER_MODULES: list[str] = []
filter_env = os.environ.get('FILTER', '').strip()
if filter_env:
    FILTER_MODULES = [m.strip() for m in filter_env.split(',') if m.strip()]

# Tracking state
bindings: dict[str, dict] = {}  # zig_path -> binding object
visited: set[str] = set()
queue: deque[str] = deque()
start_time: float = 0.0
last_save_count: int = 0


def matches_filter(path: str) -> bool:
    """Check if a path matches the filter (if any filter is set)."""
    if not FILTER_MODULES:
        return True  # No filter = include everything
    
    # Check if path starts with any of the filter modules
    for mod in FILTER_MODULES:
        if path == mod or path.startswith(mod + '.'):
            return True
    return False


def format_eta(seconds: float) -> str:
    """Format seconds into human-readable time."""
    if seconds <= 0:
        return "calculating..."
    td = timedelta(seconds=int(seconds))
    if td.total_seconds() < 60:
        return f"{int(td.total_seconds())}s"
    elif td.total_seconds() < 3600:
        return f"{int(td.total_seconds() // 60)}m {int(td.total_seconds() % 60)}s"
    else:
        hours = int(td.total_seconds() // 3600)
        mins = int((td.total_seconds() % 3600) // 60)
        return f"{hours}h {mins}m"


def progress_bar(current: int, total: int, width: int = 40) -> str:
    """Generate a text-based progress bar."""
    if total == 0:
        return "[" + "?" * width + "]"
    
    pct = current / total
    filled = int(width * pct)
    bar = "█" * filled + "░" * (width - filled)
    return f"[{bar}] {pct*100:5.1f}%"


def log_progress(msg: str, visited_count: int, queue_size: int, fn_count: int):
    """Print progress with bar and ETA."""
    elapsed = time.time() - start_time
    total_estimated = visited_count + queue_size
    
    if visited_count > 1:
        rate = visited_count / elapsed
        remaining = queue_size / rate if rate > 0 else 0
        eta = format_eta(remaining)
    else:
        eta = "calculating..."
    
    bar = progress_bar(visited_count, total_estimated)
    
    print(f"\r{bar} | Pages: {visited_count:>5}/{total_estimated:<6} | "
          f"Functions: {fn_count:>5} | ETA: {eta:<12} | {msg[:30]:<30}", 
          end="", flush=True)


def log_function(binding: dict):
    """Print newly discovered function and save debug JSON."""
    # ANSI green color for function output
    print(f"\n\033[92m+ {binding['zig_path']}\033[0m", flush=True)
    
    # Write debug JSON for real-time viewing
    with open(DEBUG_PATH, 'w') as f:
        json.dump(binding, f, indent=2)
    

def save_bindings():
    """Save current bindings to JSON file, grouped by category."""
    global last_save_count
    
    # Group bindings by category (second part of zig_path: std.time.* -> time)
    categorized: dict[str, list[dict]] = {}
    
    for binding in bindings.values():
        parts = binding["zig_path"].split('.')
        category = parts[1] if len(parts) >= 2 and parts[0] == 'std' else "other"
        if category not in categorized:
            categorized[category] = []
        categorized[category].append(binding)
    
    # Sort functions within each category
    for category in categorized:
        categorized[category] = sorted(categorized[category], key=lambda x: x["zig_path"])
    
    # Sort categories alphabetically
    sorted_output = {k: categorized[k] for k in sorted(categorized.keys())}
    
    with open(OUTPUT_PATH, 'w') as f:
        json.dump(sorted_output, f, indent=2)
    
    last_save_count = len(bindings)
    print(f"\n\033[93m💾 Saved {len(bindings)} bindings ({len(categorized)} categories) to {OUTPUT_PATH}\033[0m", flush=True)


def wait_for_ready(page: Page) -> bool:
    """Wait for page to be ready after navigation."""
    try:
        page.wait_for_function(
            """() => {
                const status = document.querySelector('#status');
                const hdrName = document.querySelector('#hdrName');
                const statusHidden = !status || status.offsetParent === null || 
                                     getComputedStyle(status).display === 'none';
                const hdrVisible = hdrName && hdrName.offsetParent !== null;
                const notFound = status && status.textContent.includes('Declaration not found');
                return statusHidden || hdrVisible || notFound;
            }""",
            timeout=RENDER_TIMEOUT
        )
        
        status = page.query_selector('#status')
        if status and status.is_visible():
            text = status.inner_text()
            if "Declaration not found" in text:
                return False
        return True
    except PlaywrightTimeout:
        return False


def navigate_to_hash(page: Page, hash_route: str) -> bool:
    """Navigate to a hash route and wait for render."""
    for attempt in range(MAX_RETRIES):
        try:
            page.evaluate(f"location.hash = '{hash_route}'")
            time.sleep(NAVIGATION_DELAY)
            
            if wait_for_ready(page):
                return True
            else:
                return False
        except Exception:
            time.sleep(0.5)
    return False


def is_function_page(page: Page) -> bool:
    """
    Check if the current page is a function page (not a namespace/struct/type).
    Function pages have #fnProto visible with #fnProtoCode containing a function.
    """
    try:
        fn_proto = page.query_selector('#fnProto')
        if fn_proto and not fn_proto.evaluate('el => el.classList.contains("hidden")'):
            fn_proto_code = page.query_selector('#fnProtoCode')
            if fn_proto_code:
                code_text = fn_proto_code.inner_text().strip()
                if ' fn ' in code_text or code_text.startswith('fn '):
                    return True
        
        return False
    except Exception:
        return False


def is_namespace_or_type_page(page: Page) -> bool:
    """
    Check if the current page is a namespace, struct, or type definition page.
    """
    try:
        for sect_id in ['#sectTypes', '#sectNamespaces', '#sectFns', '#sectFields']:
            sect = page.query_selector(sect_id)
            if sect and not sect.evaluate('el => el.classList.contains("hidden")'):
                return True
        return False
    except Exception:
        return False


def extract_links_from_element(page: Page, selector: str) -> list[str]:
    """Extract all href="#std.*" links from an element."""
    links = []
    try:
        element = page.query_selector(selector)
        if element:
            anchors = element.query_selector_all('a[href^="#std."]')
            for a in anchors:
                href = a.get_attribute('href')
                if href and href.startswith('#std.'):
                    links.append(href)
    except Exception:
        pass
    return links


def collect_navigation_links(page: Page) -> list[str]:
    """Collect all navigation links from the current page."""
    all_links = []
    selectors = [
        '#listNamespaces', '#listTypes', '#listErrSets', 
        '#listValues', '#listGlobalVars', '#listFns',
        '#tldDocs', '#fnProtoCode'
    ]
    for sel in selectors:
        all_links.extend(extract_links_from_element(page, sel))
    
    seen = set()
    unique = []
    for link in all_links:
        if link not in seen:
            seen.add(link)
            unique.append(link)
    return unique


def find_matching_paren(s: str, start: int) -> int:
    """Find the index of the closing paren that matches the open paren at 'start'."""
    if start >= len(s) or s[start] != '(':
        return -1
    
    depth = 0
    i = start
    while i < len(s):
        c = s[i]
        if c == '(':
            depth += 1
        elif c == ')':
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def parse_prototype(proto_text: str) -> tuple[list[dict], str]:
    """Parse a function prototype into params and return_type."""
    params = []
    return_type = "void"
    
    if ' fn ' not in proto_text and not proto_text.strip().startswith('fn '):
        return params, return_type
    
    fn_match = re.search(r'(?:pub\s+)?fn\s+(\w+)\s*\(', proto_text)
    if not fn_match:
        return params, return_type
    
    open_paren = fn_match.end() - 1
    close_paren = find_matching_paren(proto_text, open_paren)
    
    if close_paren == -1:
        return params, return_type
    
    params_str = proto_text[open_paren + 1:close_paren].strip()
    return_type = proto_text[close_paren + 1:].strip()
    
    return_type = re.sub(r'\s*\{.*', '', return_type).strip()
    return_type = re.sub(r'\s*//.*', '', return_type).strip()
    if not return_type:
        return_type = "void"
    
    if params_str:
        param_list = split_params(params_str)
        for p in param_list:
            p = p.strip()
            if not p:
                continue
            if ':' in p:
                colon_idx = p.index(':')
                name = p[:colon_idx].strip()
                ptype = p[colon_idx + 1:].strip()
                params.append({"name": name, "type": ptype})
            else:
                params.append({"name": p, "type": None})
    
    return params, return_type


def split_params(params_str: str) -> list[str]:
    """Split parameter string by commas, respecting nesting."""
    params = []
    current = []
    depth = 0
    
    for char in params_str:
        if char in '(<[':
            depth += 1
            current.append(char)
        elif char in ')>]':
            depth -= 1
            current.append(char)
        elif char == ',' and depth == 0:
            params.append(''.join(current))
            current = []
        else:
            current.append(char)
    
    if current:
        params.append(''.join(current))
    
    return params


def extract_function_from_list_entry(container_fqn: str, dt_element, dd_element) -> Optional[dict]:
    """Extract function info from a list entry (dt/dd pair in #listFns)."""
    try:
        code_el = dt_element.query_selector('code')
        if not code_el:
            return None
        
        proto_text = code_el.inner_text().strip()
        
        if ' fn ' not in proto_text and not proto_text.startswith('fn '):
            return None
        
        fn_link = code_el.query_selector('a[href^="#std."]')
        if fn_link:
            fn_href = fn_link.get_attribute('href')
            fn_name = fn_link.inner_text().strip()
            zig_path = fn_href.lstrip('#') if fn_href else f"{container_fqn}.{fn_name}"
        else:
            match = re.search(r'(?:pub\s+)?fn\s+(\w+)', proto_text)
            if match:
                fn_name = match.group(1)
                zig_path = f"{container_fqn}.{fn_name}"
            else:
                return None
        
        # Apply filter
        if not matches_filter(zig_path):
            return None
        
        doc = None
        if dd_element:
            doc_text = dd_element.inner_text().strip()
            if doc_text:
                doc = doc_text.split('\n')[0].strip()
                if len(doc) > 200:
                    doc = doc[:197] + "..."
        
        params, return_type = parse_prototype(proto_text)
        
        return {
            "zig_path": zig_path,
            "params": params,
            "return_type": return_type,
            "doc": doc
        }
    except Exception as e:
        print(f"\n\033[91mError parsing: {e}\033[0m", flush=True)
        return None


def extract_functions_from_page(page: Page, container_fqn: str) -> list[str]:
    """Extract functions from #listFns on the current page."""
    global last_save_count
    fn_hashes = []
    
    try:
        sect_fns = page.query_selector('#sectFns')
        if not sect_fns or sect_fns.evaluate('el => el.classList.contains("hidden")'):
            return fn_hashes
        
        list_fns = page.query_selector('#listFns')
        if not list_fns:
            return fn_hashes
        
        entries = list_fns.query_selector_all('dt')
        
        for dt in entries:
            try:
                dd = dt.evaluate_handle('el => el.nextElementSibling')
                dd_element = dd.as_element() if dd else None
                
                if dd_element:
                    tag = dd_element.evaluate('el => el.tagName')
                    if tag != 'DD':
                        dd_element = None
                
                binding = extract_function_from_list_entry(container_fqn, dt, dd_element)
                if binding:
                    zig_path = binding["zig_path"]
                    if zig_path not in bindings:
                        bindings[zig_path] = binding
                        fn_hashes.append(f"#{zig_path}")
                        log_function(binding)
                        
                        if len(bindings) - last_save_count >= SAVE_INTERVAL:
                            save_bindings()
                    
            except Exception:
                continue
                
    except Exception:
        pass
    
    return fn_hashes


def extract_function_detail(page: Page, zig_path: str):
    """Extract detailed function info from a function page."""
    global last_save_count
    
    # Apply filter
    if not matches_filter(zig_path):
        return
    
    try:
        if not is_function_page(page):
            return
        
        fn_proto = page.query_selector('#fnProtoCode')
        if not fn_proto:
            return
            
        proto_text = fn_proto.inner_text().strip()
        
        if ' fn ' not in proto_text and not proto_text.startswith('fn '):
            return
        
        params, return_type = parse_prototype(proto_text)
        
        if zig_path in bindings:
            bindings[zig_path]["params"] = params
            bindings[zig_path]["return_type"] = return_type
        else:
            doc = None
            tld_docs = page.query_selector('#tldDocs')
            if tld_docs:
                doc_text = tld_docs.inner_text().strip()
                if doc_text:
                    doc = doc_text.split('\n')[0].strip()
                    if len(doc) > 200:
                        doc = doc[:197] + "..."
            
            bindings[zig_path] = {
                "zig_path": zig_path,
                "params": params,
                "return_type": return_type,
                "doc": doc
            }
            log_function(bindings[zig_path])
            
            if len(bindings) - last_save_count >= SAVE_INTERVAL:
                save_bindings()
                    
    except Exception:
        pass


def should_visit(path: str) -> bool:
    """Check if a path should be visited based on filter."""
    if not FILTER_MODULES:
        return True  # No filter = visit everything
    
    # Always visit "std" root
    if path == "std":
        return True
    
    # Visit if it matches any filter prefix
    for mod in FILTER_MODULES:
        if path == mod or path.startswith(mod + '.') or mod.startswith(path + '.'):
            return True
    
    return False


def crawl(page: Page):
    """Main BFS crawl of the documentation."""
    global start_time
    start_time = time.time()
    
    # Start from filter modules if set, otherwise from std root
    if FILTER_MODULES:
        for mod in FILTER_MODULES:
            queue.append(f"#{mod}")
    else:
        queue.append("#std")
    
    print("\n" + "="*80)
    print("🔍 Zig Standard Library Scraper")
    if FILTER_MODULES:
        print(f"📋 Filter: {', '.join(FILTER_MODULES)}")
    print("="*80 + "\n")
    
    while queue:
        current = queue.popleft()
        
        if current in visited:
            continue
        
        container_fqn = current.lstrip('#')
        
        # Skip paths outside filter
        if not should_visit(container_fqn):
            continue
        
        visited.add(current)
        
        log_progress(container_fqn, len(visited), len(queue), len(bindings))
        
        if not navigate_to_hash(page, current):
            continue
        
        if is_function_page(page):
            extract_function_detail(page, container_fqn)
        elif is_namespace_or_type_page(page):
            fn_hashes = extract_functions_from_page(page, container_fqn)
            for fh in fn_hashes:
                if fh not in visited:
                    queue.append(fh)
        
        new_links = collect_navigation_links(page)
        for link in new_links:
            if link not in visited:
                queue.append(link)
    
    print("\n")


def main():
    print("\n\033[96m╔══════════════════════════════════════════════════════════════╗\033[0m")
    print("\033[96m║         Zig Standard Library Documentation Scraper          ║\033[0m")
    print("\033[96m╚══════════════════════════════════════════════════════════════╝\033[0m\n")
    print(f"Target: {BASE_URL}")
    print(f"Debug output: {DEBUG_PATH}")
    if FILTER_MODULES:
        print(f"\033[93m📋 Filter: {', '.join(FILTER_MODULES)}\033[0m")
    else:
        print("📋 Filter: (none - scraping entire stdlib)")
    
    with sync_playwright() as p:
        print("\n🚀 Launching headless browser...")
        browser = p.chromium.launch(headless=True)
        context = browser.new_context(
            viewport={"width": 1280, "height": 720},
            user_agent="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36"
        )
        page = context.new_page()
        
        print("📄 Loading initial page...")
        page.goto(BASE_URL, wait_until="domcontentloaded")
        
        if not wait_for_ready(page):
            print("❌ Error: Initial page load failed")
            browser.close()
            return
        
        print("✅ Page ready, starting crawl...\n")
        
        try:
            crawl(page)
        except KeyboardInterrupt:
            print("\n\n⚠️  Interrupted by user")
        except Exception as e:
            print(f"\n\n❌ Crawl error: {e}")
        finally:
            browser.close()
    
    # Final save
    save_bindings()
    
    elapsed = time.time() - start_time
    print(f"\n\033[96m{'='*60}\033[0m")
    print(f"✨ Done! Extracted \033[92m{len(bindings)}\033[0m functions in {format_eta(elapsed)}")
    print(f"📁 Output: {OUTPUT_PATH}")
    print(f"\033[96m{'='*60}\033[0m\n")
    
    if bindings:
        print("Sample entries:")
        bindings_list = sorted(bindings.values(), key=lambda x: x["zig_path"])
        for b in bindings_list[:5]:
            print(f"  • {b['zig_path']}: {len(b['params'])} params → {b['return_type']}")


if __name__ == "__main__":
    main()
