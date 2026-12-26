"""Capture isolée d'une page de développement du projet, en lecture seule."""
import base64
import json
import re
import sys
from urllib.parse import urlsplit


def origin(url):
    if not isinstance(url, str) or len(url) > 2048 or re.search(r"[\s\\\x00-\x1f]", url):
        return None
    parts = urlsplit(url)
    if parts.scheme != "http" or not re.fullmatch(r"(?:localhost|127\.0\.0\.1):[0-9]{4,5}", parts.netloc):
        return None
    if not 1024 <= int(parts.netloc.split(":")[1]) <= 65535:
        return None
    return parts.netloc


# Mesures DOM sans transmission du texte ni du HTML du projet.
MEASURE = """() => {
  const root = document.documentElement, w = root.clientWidth;
  const issues = [], seen = new Set();
  const id = el => (el.tagName.toLowerCase() + (el.id ? '#' + el.id :
    Array.from(el.classList).slice(0, 2).map(c => '.'+c).join(''))).replace(/[^a-zA-Z0-9._#-]/g,'').slice(0,70);
  const add = (type, el, px=0) => {
    const key = type+' '+id(el);
    if (!seen.has(key) && issues.length < 20) {
      seen.add(key); issues.push({type,element:id(el),px:Math.ceil(px)});
    }
  };
  if (root.scrollWidth>w+2) add('débordement horizontal',root,root.scrollWidth-w);
  for (const el of Array.from(document.querySelectorAll('body *')).slice(0,4000)) {
    const r=el.getBoundingClientRect(), s=getComputedStyle(el);
    if (s.visibility!=='visible' || s.opacity==='0' || s.display==='none' || el.closest('[hidden],[aria-hidden=true]')) continue;
    if (el.tagName==='IMG' && el.complete && !el.naturalWidth && el.currentSrc) add('image manquante',el);
    if (r.width<1 || r.height<1) continue;
    if ((r.right>w+2 || r.left < -2) && !['absolute','fixed'].includes(s.position)) {
      let parent=el.parentElement;
      while(parent && parent!==document.body && getComputedStyle(parent).overflowX==='visible') parent=parent.parentElement;
      if (!parent || parent===document.body) add('hors cadre',el,Math.max(r.right-w,-r.left));
    }
    if (s.textOverflow!=='ellipsis' && el.clientWidth && el.childElementCount===0 && el.textContent.trim()) {
      if (['hidden','clip'].includes(s.overflowX) && el.scrollWidth>el.clientWidth+2) add('texte rogné en largeur',el,el.scrollWidth-el.clientWidth);
      if (['hidden','clip'].includes(s.overflowY) && el.scrollHeight>el.clientHeight+2) add('texte rogné en hauteur',el,el.scrollHeight-el.clientHeight);
    }
    if (el.matches('button,a[href],input,select,textarea,[role=button]') && (r.width<24 || r.height<24))
      add('petite cible interactive',el,24-Math.min(r.width,r.height));
  }
  return {width:innerWidth,height:innerHeight,documentWidth:root.scrollWidth,issues};
}"""


def render(url, width=1280, height=800, audit=False, image=True):
    site = origin(url)
    if not site or type(width) != int or type(height) != int or not (320 <= width <= 1920 and 320 <= height <= 1440):
        raise ValueError("Indique une page HTTP locale avec port et une taille entre 320 × 320 et 1920 × 1440.")
    from playwright.sync_api import sync_playwright, TimeoutError

    def restrict(route):
        req = route.request
        if req.method not in ("GET", "HEAD") or origin(req.url) != site:
            return route.abort()
        # Ne pas suivre les redirections hors de l’interception des requêtes.
        response = route.fetch(max_redirects=0, timeout=8000)
        if 300 <= response.status < 400:
            location = response.headers.get("location", "")
            from urllib.parse import urljoin
            if origin(urljoin(req.url, location)) != site:
                return route.abort()
        route.fulfill(response=response)

    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel="msedge", headless=True, timeout=10000,
            args=["--disable-background-networking", "--disable-extensions", "--disable-sync",
                  "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost"])
        context = browser.new_context(viewport={"width": width, "height": height},
            service_workers="block", accept_downloads=False, reduced_motion="reduce")
        context.route("**/*", restrict)
        context.route_web_socket("**/*", lambda ws: ws.close())
        page = context.new_page()
        response = page.goto(url, wait_until="load", timeout=12000)
        if not response or not response.ok or origin(page.url) != site:
            raise ValueError("La page locale ne répond pas correctement.")
        try:
            page.wait_for_load_state("networkidle", timeout=2000)
        except TimeoutError:
            pass
        metrics = page.evaluate(MEASURE) if audit else None
        result = page.screenshot(type="png", animations="disabled", timeout=5000) if image else b""
        browser.close()
        if len(result) > 4 * 1024**2:
            raise ValueError("Capture trop lourde. Réduis la taille de la fenêtre.")
        if audit:
            return json.dumps({"metrics":metrics,"png":base64.b64encode(result).decode("ascii")}).encode()
        return result


if __name__ == "__main__":
    try:
        sys.stdout.buffer.write(render(**json.load(sys.stdin.buffer)))
    except Exception as exc:
        msg = str(exc) if isinstance(exc, ValueError) else "Capture impossible. Vérifie le serveur local, Edge et Playwright."
        sys.stderr.buffer.write(msg.encode("utf-8"))
        sys.exit(1)
