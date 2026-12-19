// A minimal single-client HTTP server and chat page for smolchat, written for Safari 12:
// the page is plain ES5 plus fetch and streams, with no newer CSS. It serves one request
// at a time, which is all the hardware can do anyway.
//
// POST /chat takes the message as a text body and streams the reply as chunked text. A
// 0x1e byte separates the reply from a final status line. Closing the connection stops
// generation. POST requests need an X-Smolchat header, so other websites open in Safari
// can't trigger them without a CORS preflight, which this server never approves.

#pragma once

#include <arpa/inet.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <poll.h>
#include <string>
#include <vector>

using piece_fn = std::function<bool(const char *, size_t)>;
using turn_fn  = std::function<bool(const std::string &, const piece_fn &, std::string &)>;

static const char WEB_PAGE[] = R"HTML(<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#f4f3ef">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="smolchat">
<meta name="apple-mobile-web-app-status-bar-style" content="default">
<title>smolchat</title>
<style>
  :root {
    --bg: #f4f3ef; --fg: #24231f; --card: #fff; --line: #dedcd4; --muted: #827f74;
    --accent: #2f5d50; --on-accent: #fff; --chip: #e7e5dd; --soft: #eeede7;
    --code-bg: #1f1e1c; --code-fg: #f4f3ef;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #171614; --fg: #ecebe5; --card: #222019; --line: #3b3832; --muted: #a39f93;
      --accent: #7db7a2; --on-accent: #10241d; --chip: #2d2a24; --soft: #2a2721;
      --code-bg: #0e0d0b; --code-fg: #ecebe5;
    }
  }
  * { box-sizing: border-box; }
  [hidden] { display: none !important; }
  body { margin: 0; background: var(--bg); color: var(--fg); font: 17px/1.45 -apple-system, Helvetica, Arial, sans-serif; }
  header { position: fixed; top: 0; left: 0; right: 0; z-index: 3; height: 52px; padding: 0 16px; background: var(--card); border-bottom: 1px solid var(--line); display: flex; align-items: center; justify-content: space-between; }
  h1 { margin: 0; font-size: 18px; font-weight: 600; }
  #log { max-width: 760px; margin: 0 auto; padding: 68px 16px 120px; }
  .msg { margin: 0 0 12px; padding: 10px 14px; border-radius: 14px; white-space: pre-wrap; word-wrap: break-word; }
  .user { margin-left: 15%; background: var(--accent); color: var(--on-accent); }
  .bot { margin-right: 15%; background: var(--card); border: 1px solid var(--line); }
  .bot.waiting { color: var(--muted); }
  .stats { margin: -6px 0 16px 4px; color: var(--muted); font-size: 13px; }
  footer { position: fixed; z-index: 3; bottom: 0; left: 0; right: 0; padding: 10px 16px; padding-bottom: calc(10px + env(safe-area-inset-bottom)); background: var(--card); border-top: 1px solid var(--line); }
  form { display: flex; align-items: flex-end; max-width: 728px; margin: 0 auto; }
  #box { flex: 1; min-width: 0; min-height: 44px; max-height: 140px; margin: 0; padding: 11px 12px; font: inherit; line-height: 1.3; color: var(--fg); background: var(--bg); border: 1px solid var(--line); border-radius: 10px; -webkit-appearance: none; resize: none; overflow-y: auto; }
  button { height: 44px; padding: 0 16px; font: inherit; font-size: 16px; font-weight: 600; border: 0; border-radius: 10px; background: var(--accent); color: var(--on-accent); -webkit-appearance: none; }
  form button { margin-left: 8px; }
  #reset { background: transparent; color: var(--accent); padding: 0 4px; }
  #attach, #search { margin-left: 0; margin-right: 8px; background: var(--chip); color: var(--fg); padding: 0 10px; }
  #chips { display: flex; flex-wrap: wrap; gap: 6px; max-width: 728px; margin: 0 auto 8px; }
  .chip { background: var(--chip); border-radius: 8px; padding: 3px 4px 3px 8px; font-size: 13px; display: inline-flex; align-items: center; gap: 4px; max-width: 100%; }
  .chip span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .chip button { height: auto; padding: 0 6px; background: transparent; color: var(--fg); font-size: 15px; }
  #jump { position: fixed; right: 16px; z-index: 4; bottom: 96px; height: 36px; border-radius: 18px; background: var(--card); color: var(--fg); border: 1px solid var(--line); box-shadow: 0 2px 8px rgba(0,0,0,.2); font-size: 14px; padding: 0 14px; }
  #toast { position: fixed; left: 50%; bottom: 100px; z-index: 5; transform: translateX(-50%); background: #24231f; color: #f4f3ef; padding: 8px 14px; border-radius: 18px; font-size: 14px; }
  .msg.bot { white-space: normal; }
  .msg.bot details.think { margin: 0 0 8px; border-left: 3px solid var(--line); padding-left: 10px; color: var(--muted); }
  .msg.bot details.think summary { cursor: pointer; font-size: 13px; text-transform: uppercase; letter-spacing: .04em; color: var(--muted); }
  .msg.bot .think-body { white-space: pre-wrap; font-size: 15px; margin-top: 6px; }
  .msg.bot p, .msg.bot li, .msg.bot blockquote { margin: 0 0 8px; white-space: pre-wrap; }
  .msg.bot p:last-child, .msg.bot ul:last-child, .msg.bot ol:last-child { margin-bottom: 0; }
  .msg.bot h3, .msg.bot h4, .msg.bot h5, .msg.bot h6 { margin: 10px 0 6px; line-height: 1.25; }
  .msg.bot h3 { font-size: 19px; } .msg.bot h4 { font-size: 17px; } .msg.bot h5, .msg.bot h6 { font-size: 16px; }
  .msg.bot ul, .msg.bot ol { margin: 0 0 8px; padding-left: 22px; }
  .msg.bot blockquote { border-left: 3px solid var(--line); padding-left: 10px; color: var(--muted); }
  .msg.bot pre { position: relative; background: var(--code-bg); color: var(--code-fg); border-radius: 10px; padding: 10px 12px; overflow-x: auto; margin: 0 0 8px; }
  .msg.bot pre code { font: 13px/1.4 Menlo, Courier, monospace; white-space: pre; background: transparent; padding: 0; }
  .msg.bot code { font: 13px Menlo, Courier, monospace; background: var(--soft); border-radius: 4px; padding: 1px 4px; }
  .msg.bot a { color: var(--accent); }
  .msg.bot hr { border: 0; border-top: 1px solid var(--line); margin: 10px 0; }
  .msg.bot .table-wrap { overflow-x: auto; margin: 0 0 8px; }
  .msg.bot table { border-collapse: collapse; font-size: 15px; }
  .msg.bot th, .msg.bot td { border: 1px solid var(--line); padding: 4px 8px; text-align: left; vertical-align: top; }
  .msg.bot th { background: var(--soft); font-weight: 600; }
  .msg.bot .math { font-family: "Times New Roman", Times, serif; font-size: 17px; white-space: normal; }
  .msg.bot .math.block { display: block; text-align: center; margin: 8px 0; overflow-x: auto; }
  .msg.bot .frac { display: inline-block; vertical-align: middle; text-align: center; }
  .msg.bot .frac .num { display: block; padding: 0 3px; border-bottom: 1px solid currentColor; }
  .msg.bot .frac .den { display: block; padding: 0 3px; }
  .msg.bot .sqrt .rad { border-top: 1px solid currentColor; padding: 0 2px; }
  .msg.bot sup, .msg.bot sub { font-size: 70%; line-height: 0; }
  .msg.bot .actions { margin-top: 8px; display: flex; }
  .msg.bot .actions button { height: 28px; padding: 0 10px; font-size: 13px; background: var(--chip); color: var(--fg); border-radius: 8px; margin: 0; }
  .msg.bot pre .copy-code { position: absolute; top: 6px; right: 6px; height: 24px; padding: 0 8px; font-size: 12px; background: #3a3733; color: #f4f3ef; border-radius: 6px; margin: 0; }
  .caret { display: inline-block; width: 8px; height: 17px; margin-left: 2px; vertical-align: -3px; background: var(--muted); animation: blink 1s steps(1) infinite; }
  @keyframes blink { 50% { opacity: 0; } }
</style>
</head>
<body>
<header><h1>smolchat</h1><button id="reset" type="button">New chat</button></header>
<div id="log"></div>
<button id="jump" type="button" hidden>Jump to latest</button>
<footer>
  <div id="chips"></div>
  <form id="form">
    <button id="attach" type="button" title="Attach text files">Attach</button>
    <button id="search" type="button" title="Search the web">Search</button>
    <textarea id="box" rows="1" placeholder="Ask something" aria-label="Message"></textarea>
    <input id="files" type="file" multiple hidden accept=".txt,.md,.markdown,.json,.csv,.tsv,.log,.xml,.yaml,.yml,.toml,.ini,.conf,.sh,.c,.h,.cpp,.hpp,.js,.ts,.jsx,.tsx,.py,.rb,.go,.rs,.java,.swift,.html,.css,.sql">
    <button id="send" type="submit">Send</button>
  </form>
</footer>
<div id="toast" role="status" hidden></div>
<script>
var log = document.getElementById('log');
var box = document.getElementById('box');
var send = document.getElementById('send');
var chips = document.getElementById('chips');
var filesInput = document.getElementById('files');
var jump = document.getElementById('jump');
var toastEl = document.getElementById('toast');
var footer = document.querySelector('footer');
var pending = [];
var searchCtx = null;
var busy = false;
var reader = null;
var messages = [];
var stick = true;
var touch = 'ontouchstart' in window;
var SAVE_KEY = 'smolchat.transcript.v1';

function post(path, body) {
  return fetch(path, { method: 'POST', headers: { 'X-Smolchat': '1', 'Content-Type': 'text/plain' }, body: body || '' });
}

function atBottom() {
  return window.innerHeight + window.pageYOffset >= document.documentElement.scrollHeight - 60;
}
function updateJump() {
  stick = atBottom();
  jump.hidden = stick;
}
function bottom(force) {
  if (force || stick) {
    window.scrollTo(0, document.documentElement.scrollHeight);
  }
}
function fit() {
  var h = footer.offsetHeight;
  log.style.paddingBottom = (h + 24) + 'px';
  jump.style.bottom = (h + 12) + 'px';
}
window.addEventListener('scroll', updateJump);
window.addEventListener('resize', fit);

function add(cls, text) {
  var d = document.createElement('div');
  d.className = cls;
  d.textContent = text;
  log.appendChild(d);
  bottom();
  return d;
}
function setBusy(b) { busy = b; send.textContent = b ? 'Stop' : 'Send'; }

function esc(s) {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

function inline(s) {
  var keep = [];
  function hold(html) { keep.push(html); return '\u0001' + (keep.length - 1) + '\u0002'; }
  s = s.replace(/`([^`\n]+)`/g, function (_, c) { return hold('<code>' + c + '</code>'); });
  s = s.replace(/\$([^\s$](?:[^$\n]*?[^\s$])?)\$/g, function (_, m) { return hold('<span class="math">' + tex(m) + '</span>'); });
  s = s.replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>');
  s = s.replace(/(^|[^*])\*([^*\n]+)\*/g, '$1<em>$2</em>');
  s = s.replace(/\[([^\]\n]+)\]\((https?:[^)\s]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>');
  s = s.replace(/(^|[\s(])(https?:\/\/[^\s<)]+)/g, '$1<a href="$2" target="_blank" rel="noopener">$2</a>');
  s = s.replace(/\u0001(\d+)\u0002/g, function (_, n) { return keep[n]; });
  return s;
}

// Minimal markdown for streamed replies: fenced code, headings, lists,
// blockquotes, rules and paragraphs, with inline code/bold/italic/links.
function md(src) {
  var lines = esc(src.replace(/\r\n/g, '\n')).split('\n');
  var out = '';
  var i = 0;
  function block(l, nxt) {
    return /^```/.test(l) || /^(#{1,4})\s+/.test(l) || /^\s*[-*]\s+/.test(l) ||
           /^\s*\d+[.)]\s+/.test(l) || /^&gt;\s?/.test(l) || /^\s*-{3,}\s*$/.test(l) ||
           /^\s*\$\$/.test(l) || (/\|/.test(l) && nxt && isTableRule(nxt));
  }
  while (i < lines.length) {
    var line = lines[i];
    if (/^```/.test(line)) {
      var lang = line.slice(3).replace(/[^a-zA-Z0-9+#.-]/g, '');
      i++;
      var code = [];
      while (i < lines.length && !/^```/.test(lines[i])) { code.push(lines[i]); i++; }
      i++;
      out += '<pre' + (lang ? ' data-lang="' + lang + '"' : '') + '><code>' + code.join('\n') + '</code></pre>';
      continue;
    }
    var h = line.match(/^(#{1,4})\s+(.*)$/);
    if (h) {
      var n = Math.min(h[1].length + 2, 6);
      out += '<h' + n + '>' + inline(h[2]) + '</h' + n + '>';
      i++; continue;
    }
    if (/^\s*-{3,}\s*$/.test(line)) {
      out += '<hr>'; i++; continue;
    }
    if (/^\s*\$\$/.test(line)) {
      var math = [line.replace(/^\s*\$\$/, '')];
      i++;
      while (i < lines.length && math[math.length - 1].indexOf('$$') < 0) {
        math.push(lines[i]);
        i++;
      }
      out += '<div class="math block">' + tex(math.join('\n').replace(/\$\$\s*$/, '')) + '</div>';
      continue;
    }
    if (/\|/.test(line) && i + 1 < lines.length && isTableRule(lines[i + 1])) {
      var head = tableCells(line);
      i += 2;
      out += '<div class="table-wrap"><table><thead><tr>';
      for (var hc = 0; hc < head.length; hc++) { out += '<th>' + inline(head[hc]) + '</th>'; }
      out += '</tr></thead><tbody>';
      while (i < lines.length && /\|/.test(lines[i]) && !/^\s*$/.test(lines[i])) {
        var row = tableCells(lines[i]);
        out += '<tr>';
        for (var rc = 0; rc < row.length; rc++) { out += '<td>' + inline(row[rc]) + '</td>'; }
        out += '</tr>';
        i++;
      }
      out += '</tbody></table></div>';
      continue;
    }
    if (/^\s*[-*]\s+/.test(line)) {
      out += '<ul>';
      while (i < lines.length && /^\s*[-*]\s+/.test(lines[i])) {
        out += '<li>' + inline(lines[i].replace(/^\s*[-*]\s+/, '')) + '</li>'; i++;
      }
      out += '</ul>'; continue;
    }
    if (/^\s*\d+[.)]\s+/.test(line)) {
      out += '<ol>';
      while (i < lines.length && /^\s*\d+[.)]\s+/.test(lines[i])) {
        out += '<li>' + inline(lines[i].replace(/^\s*\d+[.)]\s+/, '')) + '</li>'; i++;
      }
      out += '</ol>'; continue;
    }
    if (/^&gt;\s?/.test(line)) {
      out += '<blockquote>' + inline(line.replace(/^&gt;\s?/, '')) + '</blockquote>'; i++; continue;
    }
    if (/^\s*$/.test(line)) { i++; continue; }
    var p = [];
    while (i < lines.length && !/^\s*$/.test(lines[i]) && !block(lines[i], lines[i + 1])) { p.push(lines[i]); i++; }
    out += '<p>' + inline(p.join('\n')) + '</p>';
  }
  return out;
}

function isTableRule(l) {
  return /^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$/.test(l);
}
function tableCells(l) {
  l = l.replace(/^\s*\|/, '').replace(/\|\s*$/, '');
  var parts = l.split('|');
  for (var i = 0; i < parts.length; i++) { parts[i] = parts[i].replace(/^\s+|\s+$/g, ''); }
  return parts;
}

var MATH_SYMBOLS = {
  alpha: 'α', beta: 'β', gamma: 'γ', delta: 'δ', epsilon: 'ε', varepsilon: 'ε',
  zeta: 'ζ', eta: 'η', theta: 'θ', vartheta: 'ϑ', iota: 'ι', kappa: 'κ',
  lambda: 'λ', mu: 'μ', nu: 'ν', xi: 'ξ', pi: 'π', varpi: 'ϖ', rho: 'ρ',
  sigma: 'σ', varsigma: 'ς', tau: 'τ', upsilon: 'υ', phi: 'φ', varphi: 'ϕ',
  chi: 'χ', psi: 'ψ', omega: 'ω',
  Gamma: 'Γ', Delta: 'Δ', Theta: 'Θ', Lambda: 'Λ', Xi: 'Ξ', Pi: 'Π',
  Sigma: 'Σ', Upsilon: 'Υ', Phi: 'Φ', Psi: 'Ψ', Omega: 'Ω',
  times: '×', cdot: '·', div: '÷', pm: '±', mp: '∓', le: '≤', leq: '≤',
  ge: '≥', geq: '≥', ne: '≠', neq: '≠', approx: '≈', equiv: '≡', sim: '∼',
  propto: '∝', infty: '∞', sum: '∑', prod: '∏', int: '∫', oint: '∮',
  partial: '∂', nabla: '∇', forall: '∀', exists: '∃', in: '∈', notin: '∉',
  subset: '⊂', subseteq: '⊆', supset: '⊃', supseteq: '⊇', cup: '∪', cap: '∩',
  to: '→', rightarrow: '→', leftarrow: '←', Rightarrow: '⇒', Leftarrow: '⇐',
  leftrightarrow: '↔', mapsto: '↦', ldots: '…', dots: '…', cdots: '⋯',
  degree: '°', circ: '∘', angle: '∠', perp: '⊥', parallel: '∥',
  therefore: '∴', because: '∵', lfloor: '⌊', rfloor: '⌋', lceil: '⌈',
  rceil: '⌉', langle: '⟨', rangle: '⟩', sqrt: '√', star: '⋆', ast: '∗',
  oplus: '⊕', otimes: '⊗', quad: ' ', qquad: '  ', space: ' '
};

function mathArg(s, i) {
  while (i < s.length && s[i] === ' ') { i++; }
  if (s[i] === '{') {
    var depth = 0;
    var start = i + 1;
    for (; i < s.length; i++) {
      if (s[i] === '{') { depth++; }
      else if (s[i] === '}') { depth--; if (!depth) { return [s.slice(start, i), i + 1]; } }
    }
    return [s.slice(start), s.length];
  }
  return [s[i] || '', i + 1];
}

// A small TeX subset: greek letters and operators, sup/sub, fractions and roots.
function tex(s) {
  var out = '';
  for (var i = 0; i < s.length; i++) {
    var c = s[i];
    if (c === '\\') {
      var m = /^[a-zA-Z]+/.exec(s.slice(i + 1));
      if (m) {
        var name = m[0];
        i += name.length;
        if (name === 'frac') {
          var a = mathArg(s, i + 1); i = a[1] - 1;
          var b = mathArg(s, i + 1); i = b[1] - 1;
          out += '<span class="frac"><span class="num">' + tex(a[0]) + '</span><span class="den">' + tex(b[0]) + '</span></span>';
          continue;
        }
        if (name === 'sqrt') {
          var r = mathArg(s, i + 1); i = r[1] - 1;
          out += '<span class="sqrt">√<span class="rad">' + tex(r[0]) + '</span></span>';
          continue;
        }
        if (name === 'text' || name === 'mathrm' || name === 'operatorname') {
          var t = mathArg(s, i + 1); i = t[1] - 1;
          out += t[0];
          continue;
        }
        if (name === 'left' || name === 'right' || name === 'big' || name === 'Big' ||
            name === 'bigl' || name === 'bigr' || name === 'displaystyle') {
          continue;
        }
        out += MATH_SYMBOLS[name] || name;
        continue;
      }
      var lit = s[++i] || '';
      if (lit === ',' || lit === ';' || lit === ':' || lit === '!') { out += ' '; }
      else { out += lit; }
      continue;
    }
    if (c === '^' || c === '_') {
      var g = mathArg(s, i + 1); i = g[1] - 1;
      out += (c === '^' ? '<sup>' : '<sub>') + tex(g[0]) + (c === '^' ? '</sup>' : '</sub>');
      continue;
    }
    if (c === '{') {
      var gg = mathArg(s, i); i = gg[1] - 1;
      out += tex(gg[0]);
      continue;
    }
    if (c === '}') { continue; }
    out += c;
  }
  return out;
}

function decorate(el) {
  var pres = el.getElementsByTagName ? el.getElementsByTagName('pre') : [];
  for (var i = 0; i < pres.length; i++) {
    var b = document.createElement('button');
    b.type = 'button';
    b.className = 'copy-code';
    b.textContent = 'Copy';
    pres[i].appendChild(b);
  }
}

var lastRender = 0;
function renderReply(el, text, force, streaming) {
  var now = Date.now();
  if (!force && now - lastRender < 80) { return; }
  lastRender = now;
  var open = text.indexOf('<think');
  var close = text.indexOf('</think>');
  var think = '';
  var answer = text;
  if (close >= 0 && (open < 0 || open < close)) {
    think = text.slice(open >= 0 ? open + 7 : 0, close);
    answer = text.slice(close + 8);
  } else if (open >= 0) {
    think = text.slice(open + 7);
    answer = '';
  }
  var html = '';
  if (think.replace(/\s+/g, '')) {
    html += '<details class="think"' + (close < 0 ? ' open' : '') + '><summary>Thinking</summary><div class="think-body">' +
            esc(think) + (streaming && close < 0 ? '<span class="caret"></span>' : '') + '</div></details>';
  }
  var ans = md(answer);
  if (streaming && close >= 0 && answer) {
    if (/<\/p>\s*$/.test(ans)) { ans = ans.replace(/<\/p>\s*$/, '<span class="caret"></span></p>'); }
    else { ans += '<span class="caret"></span>'; }
  }
  el.innerHTML = html + ans;
  decorate(el);
}

function toast(text) {
  toastEl.textContent = text;
  toastEl.hidden = false;
  clearTimeout(toast._t);
  toast._t = setTimeout(function () { toastEl.hidden = true; }, 1400);
}

function legacyCopy(text) {
  var ta = document.createElement('textarea');
  ta.value = text;
  ta.setAttribute('readonly', '');
  ta.style.position = 'fixed';
  ta.style.top = '-1000px';
  document.body.appendChild(ta);
  ta.select();
  ta.setSelectionRange(0, text.length);
  var ok = false;
  try { ok = document.execCommand('copy'); } catch (e) {}
  document.body.removeChild(ta);
  return ok;
}

function copyText(text) {
  function done(ok) { toast(ok ? 'Copied' : 'Copy failed'); }
  if (navigator.clipboard && navigator.clipboard.writeText) {
    navigator.clipboard.writeText(text).then(function () { done(true); }, function () { done(legacyCopy(text)); });
  } else {
    done(legacyCopy(text));
  }
}

function addMsg(role, text) {
  var d = document.createElement('div');
  d.className = 'msg ' + role;
  if (role === 'bot') {
    var body = document.createElement('div');
    body.className = 'body';
    var actions = document.createElement('div');
    actions.className = 'actions';
    var copy = document.createElement('button');
    copy.type = 'button';
    copy.className = 'copy-msg';
    copy.textContent = 'Copy';
    actions.appendChild(copy);
    d.appendChild(body);
    d.appendChild(actions);
    d._body = body;
    d._actions = actions;
    d._raw = text || '';
    if (text) { renderReply(body, text, true, false); actions.hidden = false; }
    else { body.textContent = 'Thinking…'; d.className += ' waiting'; actions.hidden = true; }
  } else {
    d.textContent = text;
  }
  log.appendChild(d);
  messages.push({ role: role, el: d });
  bottom();
  return d;
}

log.addEventListener('click', function (e) {
  var t = e.target;
  if (t.className === 'copy-msg') {
    var msg = t;
    while (msg && String(msg.className).indexOf('msg') !== 0) { msg = msg.parentNode; }
    if (msg && msg._raw) { copyText(msg._raw); }
  } else if (t.className === 'copy-code') {
    var code = t.parentNode.getElementsByTagName('code');
    if (code.length) { copyText(code[0].textContent); }
  }
});

function drawChips() {
  chips.textContent = '';
  function chip(label, onx) {
    var c = document.createElement('span');
    c.className = 'chip';
    var t = document.createElement('span');
    t.textContent = label;
    var x = document.createElement('button');
    x.type = 'button'; x.textContent = '×'; x.setAttribute('aria-label', 'Remove ' + label);
    x.addEventListener('click', onx);
    c.appendChild(t); c.appendChild(x); chips.appendChild(c);
  }
  pending.forEach(function (f, i) {
    chip('file: ' + f.name, function () { pending.splice(i, 1); drawChips(); });
  });
  if (searchCtx) {
    chip('search: ' + searchCtx.query, function () { searchCtx = null; drawChips(); });
  }
}

var MAX_FILE = 65536;
function readFile(f) {
  var r = new FileReader();
  r.onload = function () {
    var text = String(r.result);
    var cut = text.length > MAX_FILE;
    pending.push({ name: f.name + (cut ? ' (truncated)' : ''), text: cut ? text.slice(0, MAX_FILE) : text });
    drawChips();
  };
  r.readAsText(f);
}

function save() {
  try {
    var data = [];
    for (var i = 0; i < messages.length; i++) {
      var m = messages[i];
      var text = m.role === 'user' ? m.el.textContent : m.el._raw;
      if (text) { data.push({ role: m.role, text: text }); }
    }
    if (data.length > 120) { data = data.slice(data.length - 120); }
    localStorage.setItem(SAVE_KEY, JSON.stringify(data));
  } catch (e) {}
}

function restore() {
  var raw = null;
  try { raw = localStorage.getItem(SAVE_KEY); } catch (e) {}
  if (!raw) { return; }
  var data = null;
  try { data = JSON.parse(raw); } catch (e) { return; }
  if (!data || !data.length) { return; }
  for (var i = 0; i < data.length; i++) {
    addMsg(data[i].role === 'user' ? 'user' : 'bot', String(data[i].text));
  }
  add('stats', 'restored from an earlier visit - if the server restarted, the model no longer remembers it');
  bottom(true);
}

function grow() {
  box.style.height = 'auto';
  box.style.height = Math.min(box.scrollHeight || 44, 140) + 'px';
  fit();
}

function ask() {
  if (busy) { if (reader) { try { reader.cancel(); } catch (e) {} } return; }
  var text = box.value.replace(/^\s+|\s+$/g, '');
  if (!text && !pending.length && !searchCtx) { return; }
  var payload = '';
  if (searchCtx) { payload += 'Web search results for "' + searchCtx.query + '":\n' + searchCtx.text + '\n\n'; }
  payload += text;
  if (pending.length) {
    payload += (payload ? '\n\n' : '') + pending.map(function (f) {
      return '--- file: ' + f.name + ' ---\n' + f.text + '\n--- end of ' + f.name + ' ---';
    }).join('\n\n');
  }
  var shown = text;
  if (searchCtx) { shown = (shown ? shown + '\n' : '') + '[search: ' + searchCtx.query + ']'; }
  if (pending.length) { shown = (shown ? shown + '\n' : '') + '[' + pending.map(function (f) { return f.name; }).join(', ') + ']'; }
  pending = []; searchCtx = null; drawChips();
  box.value = '';
  grow();
  addMsg('user', shown);
  var m = addMsg('bot', '');
  var s = add('stats', '');
  var started = false;
  var lastReply = '';
  function show(t) {
    var i = t.indexOf('\x1e');
    var reply = i < 0 ? t : t.slice(0, i);
    if (reply) {
      if (!started) { started = true; m.className = 'msg bot'; }
      lastReply = reply;
      m._raw = reply;
      renderReply(m._body, reply, false, i < 0);
    }
    if (i >= 0) { s.textContent = t.slice(i + 1); }
    bottom();
  }
  setBusy(true);
  post('/chat', payload).then(function (r) {
    if (!r.ok) { throw new Error('the server answered ' + r.status); }
    if (!r.body) { return r.text().then(show); }
    reader = r.body.getReader();
    var dec = new TextDecoder();
    var all = '';
    function pump() {
      return reader.read().then(function (x) {
        if (x.done) { return; }
        all += dec.decode(x.value, { stream: true });
        show(all);
        return pump();
      });
    }
    return pump();
  }).catch(function (e) {
    s.textContent = 'Error: ' + e.message;
  }).then(function () {
    if (started) {
      renderReply(m._body, lastReply, true, false);
      m._actions.hidden = false;
    } else {
      m.className = 'msg bot';
      m._body.textContent = '(no reply)';
    }
    reader = null;
    setBusy(false);
    save();
  });
}

document.getElementById('form').addEventListener('submit', function (e) { e.preventDefault(); ask(); });
document.getElementById('reset').addEventListener('click', function () {
  if (busy) { return; }
  post('/reset').then(function () {
    log.textContent = '';
    messages = [];
    save();
    updateJump();
  });
});
document.getElementById('attach').addEventListener('click', function () { filesInput.click(); });
filesInput.addEventListener('change', function () {
  for (var i = 0; i < filesInput.files.length; i++) { readFile(filesInput.files[i]); }
  filesInput.value = '';
});
document.getElementById('search').addEventListener('click', function () {
  if (busy) { return; }
  var q = box.value.replace(/^\s+|\s+$/g, '') || prompt('Search the web for:');
  if (!q) { return; }
  var s = add('stats', 'Searching for "' + q + '"…');
  post('/search', q).then(function (r) {
    if (!r.ok) { throw new Error('search failed (' + r.status + ')'); }
    return r.text();
  }).then(function (t) {
    s.textContent = '';
    searchCtx = { query: q, text: t };
    drawChips();
    if (!touch) { box.focus(); }
  }).catch(function (e) { s.textContent = 'Search error: ' + e.message; });
});
box.addEventListener('input', grow);
box.addEventListener('keydown', function (e) {
  if (e.key === 'Enter' && !e.shiftKey && !touch && !busy) { e.preventDefault(); ask(); }
  if (e.key === 'Escape' && busy && reader) { try { reader.cancel(); } catch (err) {} }
});
jump.addEventListener('click', function () { stick = true; bottom(true); updateJump(); });

restore();
fit();
grow();
if (!touch) { box.focus(); }
</script>
</body>
</html>
)HTML";

struct http_request {
    std::string method;
    std::string path;
    std::string body;
    bool has_token = false;
};

static bool send_all(int fd, const char * p, size_t n) {
    while (n > 0) {
        const ssize_t w = send(fd, p, n, 0);
        if (w < 0 && errno == EINTR) {
            continue;
        }
        if (w <= 0) {
            return false;
        }
        p += w;
        n -= (size_t) w;
    }
    return true;
}

static bool send_chunk(int fd, const char * p, size_t n) {
    char head[32];
    const int h = snprintf(head, sizeof(head), "%zx\r\n", n);
    return send_all(fd, head, h) && send_all(fd, p, n) && send_all(fd, "\r\n", 2);
}

static void respond(int fd, const char * status, const char * type, const char * body, size_t n) {
    char head[256];
    const int h = snprintf(head, sizeof(head),
        "HTTP/1.1 %s\r\nContent-Type: %s\r\nContent-Length: %zu\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        status, type, n);
    if (send_all(fd, head, h)) {
        send_all(fd, body, n);
    }
}

static void respond_text(int fd, const char * status, const std::string & text) {
    respond(fd, status, "text/plain; charset=utf-8", text.c_str(), text.size());
}

static bool read_request(int fd, http_request & req) {
    const size_t max_head = 16 * 1024;
    const size_t max_body = 4 * 1024 * 1024; // room for attached text files and search context

    std::string data;
    char buf[4096];
    size_t head_end;
    while ((head_end = data.find("\r\n\r\n")) == std::string::npos) {
        if (data.size() > max_head) {
            return false;
        }
        const ssize_t n = recv(fd, buf, sizeof(buf), 0);
        if (n <= 0) {
            return false;
        }
        data.append(buf, n);
    }

    const size_t line_end = data.find("\r\n");
    const size_t sp1 = data.find(' ');
    const size_t sp2 = sp1 == std::string::npos ? sp1 : data.find(' ', sp1 + 1);
    if (sp2 == std::string::npos || sp2 > line_end) {
        return false;
    }
    req.method = data.substr(0, sp1);
    req.path = data.substr(sp1 + 1, sp2 - sp1 - 1);
    req.path = req.path.substr(0, req.path.find('?'));

    std::string head = data.substr(0, head_end + 2);
    std::transform(head.begin(), head.end(), head.begin(), [](unsigned char c) { return (char) tolower(c); });
    req.has_token = head.find("\r\nx-smolchat:") != std::string::npos;

    size_t length = 0;
    const size_t cl = head.find("\r\ncontent-length:");
    if (cl != std::string::npos) {
        const long v = strtol(head.c_str() + cl + 17, nullptr, 10);
        if (v < 0 || (size_t) v > max_body) {
            return false;
        }
        length = (size_t) v;
    }

    req.body = data.substr(head_end + 4);
    while (req.body.size() < length) {
        const ssize_t n = recv(fd, buf, sizeof(buf), 0);
        if (n <= 0) {
            return false;
        }
        req.body.append(buf, n);
    }
    req.body.resize(length);
    return true;
}

static std::string url_encode(const std::string & s) {
    static const char hex[] = "0123456789ABCDEF";
    std::string out;
    for (size_t i = 0; i < s.size(); i++) {
        const unsigned char c = (unsigned char) s[i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
            c == '-' || c == '_' || c == '.' || c == '~') {
            out += (char) c;
        } else {
            out += '%';
            out += hex[c >> 4];
            out += hex[c & 15];
        }
    }
    return out;
}

static std::string run_capture(const std::string & cmd) {
    std::string out;
    FILE * p = popen(cmd.c_str(), "r");
    if (!p) {
        return out;
    }
    char buf[4096];
    size_t n;
    while ((n = fread(buf, 1, sizeof(buf), p)) > 0) {
        out.append(buf, n);
    }
    pclose(p);
    return out;
}

static std::string first_executable(const std::vector<std::string> & paths) {
    for (size_t i = 0; i < paths.size(); i++) {
        if (access(paths[i].c_str(), X_OK) == 0) {
            return paths[i];
        }
    }
    return std::string();
}

// Find a tool on PATH, then in extra_dirs (the roothide bootstrap bin etc.).
static std::string which_tool(const std::string & tool, const std::vector<std::string> & extra_dirs) {
    std::vector<std::string> cands;
    const char * path = getenv("PATH");
    const std::string dirs = path ? path : "/usr/bin:/bin:/usr/sbin:/sbin";
    size_t pos = 0;
    while (pos <= dirs.size()) {
        size_t end = dirs.find(':', pos);
        if (end == std::string::npos) {
            end = dirs.size();
        }
        if (end > pos) {
            cands.push_back(dirs.substr(pos, end - pos) + "/" + tool);
        }
        pos = end + 1;
    }
    for (size_t i = 0; i < extra_dirs.size(); i++) {
        cands.push_back(extra_dirs[i] + "/" + tool);
    }
    return first_executable(cands);
}

static std::string json_unescape(const std::string & s) {
    std::string out;
    for (size_t i = 0; i < s.size(); i++) {
        const char c = s[i];
        if (c != '\\' || i + 1 >= s.size()) {
            out += c;
            continue;
        }
        const char e = s[++i];
        if (e == 'n') {
            out += '\n';
        } else if (e == 't') {
            out += ' ';
        } else if (e == 'u' && i + 4 < s.size()) {
            const unsigned cp = (unsigned) strtoul(s.substr(i + 1, 4).c_str(), nullptr, 16);
            i += 4;
            if (cp < 0x80) {
                out += (char) cp;
            } else if (cp < 0x800) {
                out += (char) (0xC0 | (cp >> 6));
                out += (char) (0x80 | (cp & 0x3F));
            } else {
                out += (char) (0xE0 | (cp >> 12));
                out += (char) (0x80 | ((cp >> 6) & 0x3F));
                out += (char) (0x80 | (cp & 0x3F));
            }
        } else {
            out += e;
        }
    }
    return out;
}

// Collect "key":"value" strings from a JSON blob (enough for DuckDuckGo's reply).
static void collect_json_strings(const std::string & json, const std::string & key,
                                 std::vector<std::string> & out, size_t max_items, size_t max_len) {
    const std::string pat = "\"" + key + "\":\"";
    size_t pos = 0;
    while (out.size() < max_items && (pos = json.find(pat, pos)) != std::string::npos) {
        size_t i = pos + pat.size();
        std::string raw;
        for (; i < json.size(); i++) {
            if (json[i] == '\\' && i + 1 < json.size()) {
                raw += json[i];
                raw += json[++i];
            } else if (json[i] == '"') {
                break;
            } else {
                raw += json[i];
            }
        }
        std::string text = json_unescape(raw);
        if (!text.empty()) {
            if (text.size() > max_len) {
                text.resize(max_len);
                text += "...";
            }
            out.push_back(text);
        }
        pos = i + 1;
    }
}

static std::string strip_html(std::string s) {
    std::string out;
    bool tag = false;
    for (size_t i = 0; i < s.size(); i++) {
        const char c = s[i];
        if (c == '<') { tag = true; continue; }
        if (tag) { if (c == '>') tag = false; continue; }
        out += c;
    }
    struct { const char * from; const char * to; } ents[] = {
        { "&quot;", "\"" }, { "&#39;", "'" }, { "&amp;", "&" }, { "&lt;", "<" }, { "&gt;", ">" },
    };
    for (auto & e : ents) {
        size_t pos = 0;
        while ((pos = out.find(e.from, pos)) != std::string::npos) {
            out.replace(pos, strlen(e.from), e.to);
            pos += strlen(e.to);
        }
    }
    return out;
}

// Fetch a URL with curl or wget. Returns the body (with stderr merged, so error
// text shows up when the fetch fails) and sets err when it does not look like a
// success.
static std::string fetch_url(const std::string & url, std::string & err) {
    std::vector<std::string> extra_dirs;
    const char * jb = getenv("JBROOT");
    if (jb && *jb) {
        extra_dirs.push_back(std::string(jb) + "/usr/bin");
    }
    extra_dirs.push_back("/usr/bin");
    extra_dirs.push_back("/usr/local/bin");
    std::string out;
    const std::string curl = which_tool("curl", extra_dirs);
    if (!curl.empty()) {
        out = run_capture(curl + " -sS -m 10 '" + url + "' 2>&1");
    } else {
        const std::string wget = which_tool("wget", extra_dirs);
        if (!wget.empty()) {
            out = run_capture(wget + " -q -T 10 -O - '" + url + "' 2>&1");
        }
    }
    const size_t first = out.find_first_not_of(" \t\r\n");
    if (first == std::string::npos) {
        err = "no curl or wget found and no output - is there network access?";
        return std::string();
    }
    if (out[first] != '{' && out[first] != '[') {
        err = out.substr(first, std::min<size_t>(300, out.size() - first));
        return std::string();
    }
    err.clear();
    return out;
}

static void handle_connection(int fd, const turn_fn & turn, const std::function<void()> & reset) {
    const timeval timeout = { 15, 0 };
    const int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one)); // send each token immediately

    http_request req;
    if (!read_request(fd, req)) {
        return;
    }

    if (req.method == "GET" && req.path == "/") {
        respond(fd, "200 OK", "text/html; charset=utf-8", WEB_PAGE, sizeof(WEB_PAGE) - 1);
        return;
    }
    if (req.method != "POST" || (req.path != "/chat" && req.path != "/reset" && req.path != "/search")) {
        respond_text(fd, "404 Not Found", "not found\n");
        return;
    }
    if (!req.has_token) {
        respond_text(fd, "403 Forbidden", "missing X-Smolchat header\n");
        return;
    }
    if (req.path == "/reset") {
        reset();
        respond(fd, "204 No Content", "text/plain", "", 0);
        return;
    }
    if (req.path == "/search") {
        std::string q = req.body;
        const size_t a = q.find_first_not_of(" \t\r\n");
        const size_t b = q.find_last_not_of(" \t\r\n");
        q = a == std::string::npos ? std::string() : q.substr(a, b - a + 1);
        if (q.empty()) {
            respond_text(fd, "400 Bad Request", "empty query\n");
            return;
        }
        if (q.size() > 256) {
            q.resize(256);
        }
        const std::string url = "https://api.duckduckgo.com/?q=" + url_encode(q) +
                                "&format=json&no_html=1&skip_disambig=1";
        std::string errors;
        std::string engine;
        std::string text;

        // 1. DuckDuckGo instant answers.
        {
            std::string err;
            const std::string json = fetch_url(url, err);
            if (!err.empty()) {
                errors += "duckduckgo: " + err + "\n";
            } else {
                std::vector<std::string> items;
                collect_json_strings(json, "AbstractText", items, 1, 900);
                collect_json_strings(json, "Text", items, 6, 500);
                for (size_t i = 0; i < items.size(); i++) {
                    text += "- " + items[i] + "\n";
                }
                if (!text.empty()) {
                    engine = "duckduckgo";
                }
            }
        }

        // 2. Wikipedia search API.
        if (text.empty()) {
            const std::string wiki = "https://en.wikipedia.org/w/api.php?action=query&list=search"
                                     "&format=json&utf8=1&srlimit=6&srsearch=" + url_encode(q);
            std::string err;
            const std::string json = fetch_url(wiki, err);
            if (!err.empty()) {
                errors += "wikipedia: " + err + "\n";
            } else {
                std::vector<std::string> titles, snippets;
                collect_json_strings(json, "title", titles, 6, 120);
                collect_json_strings(json, "snippet", snippets, 6, 400);
                for (size_t i = 0; i < titles.size(); i++) {
                    text += "- " + titles[i];
                    if (i < snippets.size()) {
                        text += ": " + strip_html(snippets[i]);
                    }
                    text += "\n";
                }
                if (!text.empty()) {
                    engine = "wikipedia";
                }
            }
        }

        if (text.empty()) {
            respond_text(fd, "502 Bad Gateway",
                         "search failed:\n" + (errors.empty() ? std::string("(no results)\n") : errors));
            return;
        }
        respond_text(fd, "200 OK", "[" + engine + "]\n" + text);
        return;
    }
    if (req.body.empty()) {
        respond_text(fd, "400 Bad Request", "empty message\n");
        return;
    }

    static const char head[] =
        "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\n"
        "Transfer-Encoding: chunked\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";
    if (!send_all(fd, head, sizeof(head) - 1)) {
        return;
    }

    std::string stats;
    const bool ok = turn(req.body, [fd](const char * p, size_t n) { return send_chunk(fd, p, n); }, stats);
    const std::string tail = std::string("\x1e") + (ok ? "" : "Error: ") + stats;
    if (send_chunk(fd, tail.c_str(), tail.size())) {
        send_all(fd, "0\r\n\r\n", 5);
    }
}

// Set by smolchat_request_stop() (the app's Stop/Switch model): the accept loop
// polls with a timeout and exits, so the engine can be unloaded and restarted
// in-process instead of relaunching the app.
static std::atomic<bool> g_http_stop{ false };
extern "C" void smolchat_http_stop() {
    g_http_stop = true;
}

static int serve_http(const std::string & host, int port, const turn_fn & turn, const std::function<void()> & reset) {
    signal(SIGPIPE, SIG_IGN); // a closed page must not kill the server
    g_http_stop = false;

    const int srv = socket(AF_INET, SOCK_STREAM, 0);
    if (srv < 0) {
        perror("socket");
        return 1;
    }
    const int one = 1;
    setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));

    sockaddr_in addr = {};
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t) port);
    if (inet_pton(AF_INET, host.c_str(), &addr.sin_addr) != 1) {
        fprintf(stderr, "error: --host must be an IPv4 address\n");
        return 1;
    }
    if (bind(srv, (sockaddr *) &addr, sizeof(addr)) != 0 || listen(srv, 8) != 0) {
        perror("bind");
        return 1;
    }

    printf("smolchat serving on http://%s:%d/\n", host.c_str(), port);
    fflush(stdout);

    while (!g_http_stop) {
        // poll with a timeout so a stop request interrupts accept()
        pollfd pfd = { srv, POLLIN, 0 };
        const int pr = poll(&pfd, 1, 200);
        if (g_http_stop) {
            break;
        }
        if (pr < 0) {
            if (errno == EINTR) {
                continue;
            }
            perror("poll");
            close(srv);
            return 1;
        }
        if (pr == 0 || !(pfd.revents & POLLIN)) {
            continue;
        }
        const int fd = accept(srv, nullptr, nullptr);
        if (fd < 0) {
            if (errno == EINTR || errno == ECONNABORTED) {
                continue;
            }
            perror("accept");
            close(srv);
            return 1;
        }
        handle_connection(fd, turn, reset);
        close(fd);
    }
    close(srv);
    return 0;
}
