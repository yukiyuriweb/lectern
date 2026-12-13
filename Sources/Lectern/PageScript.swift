/// Applied to every page of reading mode, in the app's own script world, so it works with the
/// book's JavaScript turned off. The layout and dark mode are Quire's; the rest finds and reports
/// the reading position.
enum PageScript {
    static let source = """
    (() => {
      const style = document.createElement('style');
      style.textContent = `
        :root { color-scheme: light dark; }
        html { padding: 24px 48px 64px; scroll-behavior: auto !important; }
        ::highlight(lectern) { background-color: var(--lectern-highlight, rgba(0, 122, 255, 0.28)); }
        body { max-width: 720px !important; margin-left: auto !important; margin-right: auto !important; }
        img, svg, video { max-width: 100%; height: auto; }
        @media (prefers-color-scheme: dark) {
          html { background: #1e1e1e; color: #dcdcdc; }
          /* Hidden until the book's own colours have been darkened (see darken below). */
          html:not(.lectern-ready) body { visibility: hidden !important; }
          /* Images may be dark drawings on a transparent background: give them a white one, except
             SVG drawn in the text colour (e.g. MathJax), which follows dark mode by itself, and
             black-and-grey SVG images (.lectern-ink), inverted to match the text instead. */
          img:not(.lectern-ink), :not(svg) > svg:not(:has([fill="currentColor" i], [stroke="currentColor" i])) { background: #fff; }
          img.lectern-ink { filter: invert(0.86); }
        }`;
      (document.head || document.documentElement).prepend(style);

      // Dark mode for books whose CSS sets its own colours (code blocks, tables, quotes, headings):
      // flip the lightness of every colour the page actually uses, keeping its hue. Light
      // backgrounds become dark, dark text and accents become light. Images are left alone.
      const dark = matchMedia('(prefers-color-scheme: dark)');
      const changed = [];  // [element, property, previous inline value, previous priority]
      const parse = (color) => {
        if (!color.startsWith('rgb')) return null;
        const p = color.slice(color.indexOf('(') + 1, color.lastIndexOf(')')).split(/[ ,/]+/).filter(Boolean).map(parseFloat);
        return p.length >= 3 ? [p[0] / 255, p[1] / 255, p[2] / 255, p.length > 3 ? p[3] : 1] : null;
      };
      const remap = (color, lightness) => {
        const c = parse(color);
        if (!c || c[3] === 0) return null;
        const [r, g, b] = c, max = Math.max(r, g, b), min = Math.min(r, g, b), l = (max + min) / 2, d = max - min;
        const to = lightness(l);
        if (to === null) return null;
        // Keep the chroma (d), not the HSL saturation: an off-white paper colour has a high
        // saturation, and keeping that would turn it into a strong brown when darkened.
        const h = d === 0 ? 0 : max === r ? ((g - b) / d + 6) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
        const k = (n) => (n + h * 2) % 12, a = Math.min(d / 2, to, 1 - to);
        const f = (n) => Math.round(255 * (to - a * Math.max(-1, Math.min(k(n) - 3, 9 - k(n), 1))));
        return `rgba(${f(0)}, ${f(8)}, ${f(4)}, ${c[3]})`;
      };
      const text = (l) => l < 0.6 ? Math.max(1 - l, 0.6) : null;
      const background = (l) => l > 0.4 ? 0.12 + (1 - l) * 0.3 : null;
      const rule = (l) => Math.min(Math.max(1 - l, 0.25), 0.75);
      const darken = () => {
        const html = 'http://www.w3.org/1999/xhtml', skip = new Set(['IMG', 'VIDEO', 'CANVAS', 'IFRAME']);
        const plan = [], pseudoRules = [];
        const add = (el, property, value) => { if (value) plan.push([el, property, value]); };
        for (const el of [document.documentElement, ...document.documentElement.querySelectorAll('body, body *')]) {
          if (el.namespaceURI !== html || skip.has(el.tagName.toUpperCase())) continue;  // SVG, MathML, images
          const cs = getComputedStyle(el);
          // Every element, even if its colour equals its parent's: a rule may set the same colour
          // on it, and then it wouldn't inherit the parent's new one.
          add(el, 'color', remap(cs.color, text));
          add(el, 'background-color', remap(cs.backgroundColor, background));
          for (const side of ['top', 'right', 'bottom', 'left']) {
            if (cs.getPropertyValue(`border-${side}-style`) !== 'none' && parseFloat(cs.getPropertyValue(`border-${side}-width`)) > 0)
              add(el, `border-${side}-color`, remap(cs.getPropertyValue(`border-${side}-color`), rule));
          }
          // ::before / ::after can't take inline styles; they get rules in a stylesheet instead.
          for (const pseudo of ['::before', '::after']) {
            const ps = getComputedStyle(el, pseudo);
            if (ps.content === 'none' || ps.content === 'normal') continue;
            const color = remap(ps.color, text), back = remap(ps.backgroundColor, background);
            if (!color && !back) continue;
            const id = el.dataset.lecternPseudo ??= String(pseudoRules.length);
            pseudoRules.push(`[data-lectern-pseudo="${id}"]${pseudo} {${color ? ` color: ${color} !important;` : ''}${back ? ` background-color: ${back} !important;` : ''} }`);
          }
        }
        // Read everything first, then write, so the styles are computed once.
        for (const [el, property, value] of plan) {
          changed.push([el, property, el.style.getPropertyValue(property), el.style.getPropertyPriority(property)]);
          el.style.setProperty(property, value, 'important');
        }
        if (pseudoRules.length) {
          const sheet = document.createElement('style');
          sheet.id = 'lectern-pseudo';
          sheet.textContent = pseudoRules.join('\\n');
          document.documentElement.append(sheet);
        }
      };
      const restore = () => {
        for (const [el, property, value, priority] of changed.reverse()) el.style.setProperty(property, value, priority);
        changed.length = 0;
        document.getElementById('lectern-pseudo')?.remove();
        for (const el of document.querySelectorAll('[data-lectern-pseudo]')) delete el.dataset.lecternPseudo;
      };
      const ready = () => document.documentElement.classList.add('lectern-ready');
      const loaded = () => { try { if (dark.matches) darken(); } finally { ready(); } };
      // Injected at document end, which can come after load on a page with nothing left to fetch.
      if (document.readyState === 'complete') loaded(); else addEventListener('load', loaded, { once: true });
      setTimeout(ready, 3000);  // never leave the page hidden, even if load is slow
      dark.addEventListener('change', () => { restore(); if (dark.matches) darken(); });

      window.lecternMarkInk = (urls) => {
        const ink = new Set(urls);
        for (const img of document.images) if (ink.has(img.src)) img.classList.add('lectern-ink');
      };

      // Text without whitespace, ruby readings and other text that isn't read, so it can be matched
      // against the parsed sentences (see ReadingSync), with each character's node and offset.
      const skip = new Set(['rt', 'rp', 'script', 'style', 'svg', 'math', 'noscript', 'head', 'title']);
      let index = null;
      const buildIndex = () => {
        const root = document.body || document.documentElement, chars = [], nodes = [], offsets = [];
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, { acceptNode(n) {
          for (let e = n.parentElement; e; e = e.parentElement) {
            if (skip.has(e.localName.toLowerCase())) return NodeFilter.FILTER_REJECT;
            if (e === root) break;
          }
          return NodeFilter.FILTER_ACCEPT;
        } });
        for (let n; (n = walker.nextNode());) {
          const t = n.data;
          for (let i = 0; i < t.length; i++) if (!/\\s/.test(t[i])) { chars.push(t[i]); nodes.push(n); offsets.push(i); }
        }
        return { text: chars.join(''), nodes, offsets };
      };
      const getIndex = () => (index ??= buildIndex());
      const rangeOf = (start, length) => {
        const idx = getIndex(), end = Math.min(start + Math.max(length, 1), idx.nodes.length) - 1;
        const range = document.createRange();
        range.setStart(idx.nodes[start], idx.offsets[start]);
        range.setEnd(idx.nodes[end], idx.offsets[end] + 1);
        return range;
      };
      const find = (text, occurrence) => {
        const all = getIndex().text;
        let at = -1;
        for (let k = 0; k <= occurrence; k++) {
          at = all.indexOf(text, at + 1);
          if (at < 0) return occurrence > 0 ? find(text, 0) : (text.length > 12 ? find(text.slice(0, 12), 0) : -1);
        }
        return at;
      };

      // Scrolls made here are not reported as the reader's position; scrolls made by the reader are.
      let anchor = 0;
      // A sentence brought into view starts this far down, and the line there is the reading position.
      const topMargin = 24;
      window.lecternSetHighlight = (color) => document.documentElement.style.setProperty('--lectern-highlight', color);
      window.lecternClearHighlight = () => CSS.highlights?.delete('lectern');
      window.lecternScroll = (fraction) => {
        scrollTo(0, fraction * (document.documentElement.scrollHeight - innerHeight));
        anchor = scrollY;
        lecternReport(false);
      };
      // Brings a sentence to the top of the view, or while reading aloud, once it leaves the view, a
      // fifth of the way down. While reading aloud it is highlighted.
      window.lecternShow = (text, occurrence, length, follow, highlight) => {
        const start = find(text, occurrence);
        if (start < 0) { if (!follow) lecternScroll(0); return; }
        const range = rangeOf(start, length);
        if (highlight && window.Highlight) CSS.highlights.set('lectern', new Highlight(range));
        else CSS.highlights?.delete('lectern');
        const rect = range.getClientRects()[0] || range.getBoundingClientRect();
        if (!follow || rect.top < innerHeight * 0.08 || rect.bottom > innerHeight * 0.85) {
          scrollTo(0, scrollY + rect.top - (follow ? innerHeight * 0.2 : topMargin));
        }
        anchor = scrollY;
        lecternReport(false);
      };

      // The text from the first line at the top of the view.
      const topText = () => {
        const idx = getIndex();
        let lo = 0, hi = idx.nodes.length;
        while (lo < hi) {
          const mid = (lo + hi) >> 1;
          if (rangeOf(mid, 1).getBoundingClientRect().top >= topMargin - 6) hi = mid; else lo = mid + 1;
        }
        return idx.text.slice(lo, lo + 48);
      };
      window.lecternReport = (user) => {
        const max = document.documentElement.scrollHeight - innerHeight;
        webkit.messageHandlers.position.postMessage({
          user, text: user ? topText() : '', top: scrollY <= 1, bottom: scrollY >= max - 1,
        });
      };
      // The text from a point on the page: what was clicked, for reading aloud from there.
      const textAt = (x, y) => {
        const caret = document.caretRangeFromPoint(x, y);
        if (!caret) return '';
        const idx = getIndex(), node = caret.startContainer, offset = caret.startOffset;
        for (let k = 0; k < idx.nodes.length; k++) {
          const n = idx.nodes[k];
          if (n === node ? idx.offsets[k] >= offset : node.compareDocumentPosition(n) & Node.DOCUMENT_POSITION_FOLLOWING)
            return idx.text.slice(k, k + 48);
        }
        return '';
      };
      addEventListener('dblclick', (e) => {
        webkit.messageHandlers.position.postMessage({ kind: 'start', text: textAt(e.clientX, e.clientY) });
      });
      addEventListener('contextmenu', (e) => {
        webkit.messageHandlers.position.postMessage({ kind: 'context', text: textAt(e.clientX, e.clientY) });
      });

      let timer = null;
      addEventListener('scroll', () => {
        clearTimeout(timer);
        timer = setTimeout(() => {
          const user = Math.abs(scrollY - anchor) > 2;
          anchor = scrollY;
          lecternReport(user);
        }, 250);
      }, { passive: true });
    })();
    """
}
