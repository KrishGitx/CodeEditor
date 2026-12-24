"""
CustomApi.py - Playwright-powered ChatGPT API Bridge for POD Studio AI Assistant
Uses a single dedicated background thread to guarantee Playwright thread affinity across all turns.
"""

import sys
import os
import time
import threading
import queue
import re


class ChatGPTClient:
    _instance = None
    _lock = threading.Lock()

    def __new__(cls, *args, **kwargs):
        with cls._lock:
            if cls._instance is None:
                cls._instance = super(ChatGPTClient, cls).__new__(cls)
                cls._instance._initialized = False
            return cls._instance

    def __init__(self, headless=True):
        if self._initialized:
            return
        self.headless = headless
        self._task_queue = queue.Queue()
        self._cancel_event = threading.Event()
        self._browser_process_pid = None
        self.is_connected = False
        self._thread = threading.Thread(target=self._worker_loop, daemon=True)
        self._thread.start()
        self._initialized = True

    def _worker_loop(self):
        """Dedicated background thread managing Playwright instance for 100% thread affinity."""
        playwright = None
        browser = None
        context = None
        page = None

        def init_browser():
            nonlocal playwright, browser, context, page
            try:
                from playwright.sync_api import sync_playwright
                if not playwright:
                    playwright = sync_playwright().start()
                launch_args = [
                    "--disable-blink-features=AutomationControlled",
                    "--no-sandbox",
                    "--disable-setuid-sandbox",
                    "--disable-dev-shm-usage",
                    "--disable-extensions",
                    "--disable-gpu",
                    "--disable-background-networking",
                    "--disable-default-apps",
                    "--disable-sync",
                    "--no-first-run",
                    "--no-default-browser-check",
                    "--disable-features=TranslateUI",
                ]
                ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"
                if not browser:
                    browser = playwright.chromium.launch(headless=self.headless, args=launch_args)
                    try:
                        impl_proc = getattr(getattr(browser, "_impl_obj", None), "_browser_process", None)
                        if impl_proc and getattr(impl_proc, "pid", None):
                            self._browser_process_pid = impl_proc.pid
                    except Exception:
                        pass
                if self._cancel_event.is_set():
                    return False
                if not context:
                    context = browser.new_context(
                        user_agent=ua,
                        viewport={"width": 1920, "height": 1080},
                        locale="en-US",
                        timezone_id="Asia/Kolkata",
                    )
                if not page or page.is_closed():
                    page = context.new_page()

                    # Block heavy fonts and media to cut page load time while allowing image uploads/previews
                    def _route_filter(route):
                        if route.request.resource_type in ("media", "font"):
                            route.abort()
                        else:
                            route.continue_()

                    try:
                        page.route("**/*", _route_filter)
                    except Exception:
                        pass

                    page.goto("https://chatgpt.com/", wait_until="domcontentloaded", timeout=25000)
                    try:
                        page.wait_for_selector('html[data-octane-home-behavior-ready], #prompt-textarea', timeout=8000)
                    except Exception:
                        pass
                    dismiss_modals(page)
                self.is_connected = True
                print("[CustomApi] Successfully connected to ChatGPT service.")
                return True
            except Exception as e:
                print(f"[CustomApi] Playwright connection error in worker thread: {e}")
                self.is_connected = False
                return False

        def dismiss_modals(p):
            if not p or p.is_closed():
                return
            try:
                # 1. Detect #mobile-auth-dialog or auth/login modal and click its Close button
                dialog = p.locator('#mobile-auth-dialog, [data-testid="auth-dialog"]').first
                if dialog.count() > 0 and dialog.is_visible():
                    print("[CustomApi] ChatGPT auth dialog detected — closing popup")
                    closed = False
                    try:
                        close_btn = dialog.locator('button[aria-label="Close"], button[aria-label="close"]').first
                        if close_btn.count() > 0 and close_btn.is_visible():
                            close_btn.click(timeout=1500)
                            closed = True
                        else:
                            close_btn_alt = p.locator('#mobile-auth-dialog button[aria-label="Close"], #mobile-auth-dialog [aria-label="Close"]').first
                            if close_btn_alt.count() > 0 and close_btn_alt.is_visible():
                                close_btn_alt.click(timeout=1500)
                                closed = True
                    except Exception as close_err:
                        print(f"[CustomApi] Failed to close ChatGPT auth dialog: {close_err}")

                    if closed:
                        try:
                            dialog.wait_for(state="hidden", timeout=3000)
                            print("[CustomApi] ChatGPT auth dialog closed — continuing request")
                        except Exception:
                            if dialog.count() > 0 and dialog.is_visible():
                                print("[CustomApi] Failed to close ChatGPT auth dialog")
                            else:
                                print("[CustomApi] ChatGPT auth dialog closed — continuing request")
                        time.sleep(0.2)
                    else:
                        print("[CustomApi] Failed to close ChatGPT auth dialog")

                # 2. Dismiss 'Stay logged out' button if present
                stay_logged_out = p.locator('a[href="#"], button', has_text="Stay logged out")
                if stay_logged_out.count() > 0 and stay_logged_out.first.is_visible():
                    stay_logged_out.first.click(timeout=1000)
                    time.sleep(0.2)
            except Exception:
                pass

        def is_auth_dialog_blocking(p):
            if not p or p.is_closed():
                return False
            try:
                dialog = p.locator('#mobile-auth-dialog, [data-testid="auth-dialog"]').first
                if dialog.count() > 0 and dialog.is_visible():
                    return True
            except Exception:
                pass
            return False

        def get_active_textbox(p):
            dismiss_modals(p)
            if is_auth_dialog_blocking(p):
                return None
            selectors = [
                '#prompt-textarea',
                'div[contenteditable="true"]',
                'textarea[placeholder*="Message"]',
                'textarea[data-id="root"]',
                'textarea',
                '[data-placeholder]'
            ]
            for sel in selectors:
                try:
                    loc = p.locator(sel).first
                    if loc.count() > 0 and loc.is_visible():
                        return loc
                except Exception:
                    continue
            try:
                tb = p.get_by_role("textbox").first
                if tb.count() > 0 and tb.is_visible():
                    return tb
            except Exception:
                pass
            return None

        # Proactively warm browser connection in the background so the first request has zero cold-start delay
        if not self._cancel_event.is_set():
            try:
                init_browser()
            except Exception as prewarm_err:
                print(f"[CustomApi] Background warm-up notice: {prewarm_err}")

        # Main task loop on dedicated thread
        while not self._cancel_event.is_set():
            try:
                task = self._task_queue.get(timeout=0.5)
            except queue.Empty:
                continue
            if task is None:
                self._task_queue.task_done()
                break

            action, args, result_holder, done_event = task
            try:
                if action == "connect":
                    if not self.is_connected or not page or page.is_closed():
                        init_browser()
                    result_holder["success"] = self.is_connected

                elif action == "reset":
                    if page and not page.is_closed():
                        try:
                            new_chat_btn = page.locator('a[href="/"], a[data-testid="new-chat-button"], button[aria-label="New chat"]').first
                            if new_chat_btn.count() > 0 and new_chat_btn.is_visible():
                                new_chat_btn.click()
                            else:
                                page.goto("https://chatgpt.com/", wait_until="domcontentloaded", timeout=15000)
                            time.sleep(0.5)
                            dismiss_modals(page)
                        except Exception as e:
                            print(f"[CustomApi] Reset conversation notice: {e}")
                    result_holder["success"] = True

                elif action == "ask":
                    prompt = args.get("prompt", "")
                    image_paths = [p for p in (args.get("image_paths") or []) if p and os.path.isfile(p)]
                    chunk_callback = args.get("chunk_callback", None)
                    task_cancel = args.get("cancel_event", None)

                    def _execute_ask_once():
                        nonlocal page
                        if not self.is_connected or not page or page.is_closed():
                            if not init_browser():
                                raise RuntimeError("Could not establish connection with ChatGPT service.")

                        dismiss_modals(page)

                        # Ensure Octane/React composer JS is hydrated before interacting
                        try:
                            page.wait_for_selector('html[data-octane-home-behavior-ready], #prompt-textarea', timeout=5000)
                        except Exception:
                            pass

                        # Locate active textbox (wait up to 7.5s for cold-start hydration)
                        textbox = None
                        for _ in range(50):
                            if self._cancel_event.is_set() or (task_cancel and task_cancel.is_set()):
                                raise RuntimeError("AI request cancelled.")
                            dismiss_modals(page)
                            textbox = get_active_textbox(page)
                            if textbox:
                                break
                            if self._cancel_event.wait(0.15):
                                raise RuntimeError("AI request cancelled.")

                        if not textbox:
                            raise RuntimeError("Chat input textbox not found or busy.")

                        # Track count of existing assistant messages before sending new prompt
                        try:
                            initial_assistant_count = page.locator('[data-message-role="assistant"], [data-message-author-role="assistant"]').count()
                        except Exception:
                            initial_assistant_count = 0

                        # Enter prompt
                        try:
                            textbox.click(timeout=3000)
                        except Exception as click_err:
                            dismiss_modals(page)
                            try:
                                textbox.click(timeout=3000)
                            except Exception:
                                raise click_err

                        # Attach images if provided (via hidden/visible file input)
                        if image_paths:
                            file_input = None
                            file_selectors = [
                                'input[type="file"][accept*="image"]',
                                'form input[type="file"]',
                                'input[type="file"]',
                            ]
                            for fsel in file_selectors:
                                try:
                                    loc = page.locator(fsel).first
                                    if loc.count() > 0:
                                        file_input = loc
                                        break
                                except Exception:
                                    continue

                            if file_input is None:
                                attach_selectors = [
                                    'button[data-testid="composer-plus-btn"]',
                                    'button[aria-label*="Add files" i]',
                                    'button[aria-label*="Attach" i]',
                                    'button[aria-label*="Upload" i]',
                                ]
                                for asel in attach_selectors:
                                    try:
                                        abtn = page.locator(asel).first
                                        if abtn.count() > 0 and abtn.is_visible():
                                            abtn.click(timeout=2000)
                                            time.sleep(0.3)
                                            break
                                    except Exception:
                                        continue
                                for fsel in file_selectors:
                                    try:
                                        loc = page.locator(fsel).first
                                        if loc.count() > 0:
                                            file_input = loc
                                            break
                                    except Exception:
                                        continue

                            if file_input is None:
                                raise RuntimeError("Could not find ChatGPT image upload input.")

                            file_input.set_input_files(image_paths)
                            # Dismiss any open attach menu if still visible
                            try:
                                page.keyboard.press("Escape")
                            except Exception:
                                pass
                            # Wait for upload to finish (send button enabled or upload spinner gone)
                            time.sleep(0.4)
                            for _ in range(60):
                                if self._cancel_event.is_set() or (task_cancel and task_cancel.is_set()):
                                    raise RuntimeError("AI request cancelled.")
                                try:
                                    send_check = page.locator('button[data-testid="send-button"], button[aria-label="Send prompt"], button[data-testid="fruitjuice-send-button"]').first
                                    spinners = page.locator('[role="progressbar"], .animate-spin').count()
                                    if send_check.count() > 0 and send_check.is_enabled() and spinners == 0:
                                        break
                                except Exception:
                                    pass
                                if self._cancel_event.wait(0.25):
                                    raise RuntimeError("AI request cancelled.")
                            try:
                                textbox.click(timeout=2000)
                            except Exception:
                                pass

                        if prompt:
                            try:
                                textbox.fill(prompt)
                            except Exception:
                                try:
                                    textbox.evaluate('(el, text) => { el.innerText = text; el.dispatchEvent(new Event("input", { bubbles: true })); }', prompt)
                                except Exception:
                                    textbox.type(prompt)
                        time.sleep(0.15)

                        # Submit: prefer Send button for image uploads (Enter on an empty box can be ignored)
                        submitted = False
                        send_sel = 'button[data-testid="send-button"], button[aria-label="Send prompt"], button[data-testid="fruitjuice-send-button"]'
                        if image_paths and not prompt:
                            for _ in range(20):
                                try:
                                    sb = page.locator(send_sel).first
                                    if sb.count() > 0 and sb.is_visible() and sb.is_enabled():
                                        sb.click(timeout=2000)
                                        submitted = True
                                        break
                                except Exception:
                                    pass
                                if self._cancel_event.wait(0.2):
                                    raise RuntimeError("AI request cancelled.")

                        if not submitted:
                            textbox.press("Enter")
                            time.sleep(0.15)
                            try:
                                send_btn = page.locator(send_sel).first
                                if send_btn.count() > 0 and send_btn.is_enabled():
                                    send_btn.click(timeout=2000)
                            except Exception:
                                pass

                        # Stream response
                        stable_cycles = 0
                        previous = ""
                        last_reported_len = 0
                        full_response = ""

                        for _ in range(300):  # up to 45 seconds polling with 0.15s interval
                            if self._cancel_event.is_set() or (task_cancel and task_cancel.is_set()):
                                raise RuntimeError("AI request cancelled.")
                            if self._cancel_event.wait(0.15) or (task_cancel and task_cancel.is_set()):
                                raise RuntimeError("AI request cancelled.")
                            dismiss_modals(page)

                            messages = page.locator('[data-message-role="assistant"], [data-message-author-role="assistant"]')
                            count = messages.count()
                            if count <= initial_assistant_count:
                                continue

                            res = messages.nth(count - 1)
                            try:
                                current = res.evaluate("""(el) => {
                                    const clone = el.cloneNode(true);
                                    // Remove sr-only / accessibility headers like 'ChatGPT said:'
                                    const srOnlyEls = clone.querySelectorAll('.sr-only, [aria-label*="ChatGPT said"], [aria-label*="ChatGPT"]');
                                    srOnlyEls.forEach(s => s.remove());
                                    const headers = clone.querySelectorAll('h1, h2, h3, h4, h5, h6, span, p, div');
                                    headers.forEach(h => {
                                        if (h.innerText && /^\\s*Chat\\s*GPT\\s*said:?\\s*$/i.test(h.innerText.trim())) {
                                            h.remove();
                                        }
                                    });
                                    const pres = clone.querySelectorAll('pre');
                                    pres.forEach(pre => {
                                        let codeEl = pre.querySelector('code');
                                        let codeText = codeEl ? codeEl.innerText : pre.innerText;
                                        let lang = '';
                                        if (codeEl) {
                                            const classes = codeEl.className || '';
                                            const match = classes.match(/language-([a-zA-Z0-9_+.\\-]+)/);
                                            if (match) lang = match[1];
                                        }
                                        if (!lang) {
                                            const langSpan = pre.querySelector('span');
                                            if (langSpan && !langSpan.innerText.toLowerCase().includes('copy')) {
                                                lang = langSpan.innerText.trim();
                                            }
                                        }
                                        const marker = document.createTextNode('\\n```' + lang + '\\n' + codeText + '\\n```\\n');
                                        if (pre.parentNode) {
                                            pre.parentNode.replaceChild(marker, pre);
                                        }
                                    });
                                    return clone.innerText || clone.textContent || '';
                                }""")
                            except Exception:
                                try:
                                    md = res.locator(".markdown, [data-assistant-markdown]").first
                                    if md.count() > 0:
                                        current = md.inner_text()
                                    else:
                                        current = res.inner_text()
                                except Exception:
                                    current = ""

                            if current:
                                current = re.sub(r'^\s*Chat\s*GPT\s*said:?\s*', '', current, flags=re.IGNORECASE)
                                if len(current) > last_reported_len and chunk_callback:
                                    chunk = current[last_reported_len:]
                                    chunk_callback(chunk)
                                    last_reported_len = len(current)

                                if current == previous and len(current) > 0:
                                    stable_cycles += 1
                                else:
                                    stable_cycles = 0

                                stop_btn = page.locator('button[data-testid="stop-button"], button[aria-label="Stop generating"]')
                                is_generating = stop_btn.count() > 0 and stop_btn.first.is_visible()

                                send_btn = page.locator('button[data-testid="send-button"], button[aria-label="Send prompt"], button[data-testid="fruitjuice-send-button"]').first
                                send_ready = send_btn.count() > 0 and send_btn.is_enabled()

                                if not is_generating and len(current) > 0:
                                    if send_ready or stable_cycles >= 2:
                                        full_response = current
                                        break

                                previous = current

                        final_resp = full_response or previous
                        if final_resp:
                            final_resp = re.sub(r'^\s*Chat\s*GPT\s*said:?\s*', '', final_resp, flags=re.IGNORECASE)

                        if not final_resp:
                            raise RuntimeError("No response returned from ChatGPT service.")
                        return final_resp

                    # Attempt with automatic 1-time recovery on cold-start/hydration race
                    try:
                        result_holder["response"] = _execute_ask_once()
                    except Exception as first_err:
                        # Do not reload/retry if the request was cancelled or if an image response is already generating
                        already_cancelled = self._cancel_event.is_set() or (task_cancel and task_cancel.is_set())
                        if already_cancelled:
                            raise
                        try:
                            stop_vis = page and not page.is_closed() and page.locator('button[data-testid="stop-button"], button[aria-label="Stop generating"]').count() > 0
                        except Exception:
                            stop_vis = False
                        if image_paths and stop_vis:
                            raise
                        print(f"[CustomApi] First attempt notice ({first_err}), recovering & retrying...")
                        try:
                            if page and not page.is_closed():
                                page.goto("https://chatgpt.com/", wait_until="domcontentloaded", timeout=20000)
                                try:
                                    page.wait_for_selector('html[data-octane-home-behavior-ready], #prompt-textarea', timeout=8000)
                                except Exception:
                                    pass
                                dismiss_modals(page)
                            else:
                                self.is_connected = False
                                init_browser()
                        except Exception:
                            pass
                        result_holder["response"] = _execute_ask_once()

            except Exception as e:
                print(f"[CustomApi] Error during prompt execution: {e}")
                result_holder["error"] = str(e)
            finally:
                done_event.set()
                self._task_queue.task_done()

        # Cleanup on shutdown
        try:
            if context:
                context.close()
            if browser:
                browser.close()
            if playwright:
                playwright.stop()
        except Exception:
            pass

    def connect(self):
        result_holder = {}
        done_event = threading.Event()
        self._task_queue.put(("connect", {}, result_holder, done_event))
        done_event.wait(timeout=50.0)
        return result_holder.get("success", False)

    def reset(self, wait=True):
        result_holder = {}
        done_event = threading.Event()
        self._task_queue.put(("reset", {}, result_holder, done_event))
        if wait:
            done_event.wait(timeout=15.0)
            return result_holder.get("success", True)
        return True

    def ask(self, prompt, chunk_callback=None, cancel_event=None, image_paths=None):
        result_holder = {}
        done_event = threading.Event()
        self._task_queue.put((
            "ask",
            {
                "prompt": prompt,
                "chunk_callback": chunk_callback,
                "cancel_event": cancel_event,
                "image_paths": list(image_paths) if image_paths else [],
            },
            result_holder,
            done_event
        ))
        deadline = time.monotonic() + 60.0
        while not done_event.wait(timeout=0.15):
            if self._cancel_event.is_set() or (cancel_event and cancel_event.is_set()):
                return result_holder.get("response", "")
            if time.monotonic() >= deadline:
                break

        if "error" in result_holder:
            raise RuntimeError(result_holder["error"])

        return result_holder.get("response", "")

    def close(self):
        self._cancel_event.set()
        self.is_connected = False
        try:
            self._task_queue.put(None)
        except Exception:
            pass
        if hasattr(self, "_thread") and self._thread and self._thread.is_alive():
            self._thread.join(timeout=2.0)
        # Force-kill Chromium browser process if Playwright didn't shut down in time
        if getattr(self, "_browser_process_pid", None) and getattr(self, "_thread", None) and self._thread.is_alive():
            try:
                if sys.platform == "win32":
                    import subprocess
                    subprocess.run(
                        ["taskkill", "/F", "/T", "/PID", str(self._browser_process_pid)],
                        capture_output=True,
                        timeout=2.0
                    )
                else:
                    import signal
                    os.kill(self._browser_process_pid, signal.SIGKILL)
            except Exception:
                pass
        with ChatGPTClient._lock:
            if ChatGPTClient._instance is self:
                ChatGPTClient._instance = None


if __name__ == "__main__":
    client = ChatGPTClient(headless=False)
    if client.connect():
        while True:
            msg = input("\nEnter prompt (or 'exit'): ")
            if msg.lower() == "exit":
                break
            print("\nResponse: ", end="", flush=True)
            res = client.ask(msg, chunk_callback=lambda c: print(c, end="", flush=True))
            print()
    client.close()