/* shelfhand — 网页前端. GPL-3.0，见仓库 LICENSE
   这里只做展示和转发，所有业务逻辑都在服务端的 intake-core.ps1 里。 */
'use strict';

const $  = (s) => document.querySelector(s);
const $$ = (s) => Array.from(document.querySelectorAll(s));

let PLAN = [];
let SEL  = -1;          // 当前选中的计划行
let STATE = {};

async function api(path, body) {
  const opt = body ? { method: 'POST', body: JSON.stringify(body) } : { method: 'GET' };
  const r = await fetch(path, opt);
  return r.json();
}

// ---------------- 页签 ----------------
$$('.tab').forEach(b => b.addEventListener('click', () => {
  $$('.tab').forEach(x => x.classList.remove('active'));
  $$('.tab-panel').forEach(x => x.classList.remove('active'));
  b.classList.add('active');
  $('#tab-' + b.dataset.tab).classList.add('active');
  if (b.dataset.tab === 'settings') loadConfig();
  if (b.dataset.tab === 'undo') loadUndo();
}));

function showTab(name) {
  const b = $$('.tab').find(x => x.dataset.tab === name);
  if (b) b.click();
}

// ---------------- 状态 ----------------
async function loadState() {
  STATE = await api('/api/state');
  $('#ver').textContent = STATE.version;
  $('#ver2').textContent = STATE.version;
  $('#repoLink').href = STATE.repo;
  $('#repoLink').textContent = STATE.repo;
  $('#tmdbNotice').textContent = STATE.tmdbNotice;

  const bits = [`${STATE.platform} / PowerShell ${STATE.psVersion}`];
  bits.push(STATE.configured ? `媒体库 ${STATE.mediaRoot}` : '媒体库未配置');
  bits.push(STATE.hasKey ? 'TMDB key 已配置' : 'TMDB key 未配置');
  if (STATE.noFileLock) bits.push('本平台无强制文件锁，请等下载结束再扫描');
  $('#env').textContent = bits.join('　·　');

  if (!STATE.configured || !STATE.hasKey) {
    $('#firstRun').classList.remove('hidden');
    if (!STATE.configured) { showTab('settings'); }
  } else {
    $('#firstRun').classList.add('hidden');
  }
}

// ---------------- 入库 ----------------
/*
  这里刻意「不」轮询 /api/state 取进度。
  服务端是单线程的（一个 accept 循环、每请求一条连接），扫描期间如果前端
  每几百毫秒发一个轮询，产生连接的速度会超过服务端逐个处理的速度，
  accept 队列越堆越长，真正的 /api/scan 请求反而拿不到连接槽 —— 实测会
  卡死 40 秒以上不返回。改成不确定进度条，扫描本身很快（每个条目约 1 秒）。
  想看逐条进度请用 CLI 或 WinForms 界面，那两个是同进程内回调，没这个问题。
*/
$('#btnScan').addEventListener('click', async () => {
  $('#btnScan').disabled = true;
  $('#scanInfo').textContent = '正在扫描并查询 TMDB…';
  $('#progress').classList.remove('hidden');
  $('#progress').classList.add('indeterminate');
  $('#progress span').textContent = '正在查询 TMDB，条目多时需要几十秒';
  try {
    const r = await api('/api/scan', {});
    if (!r.ok) { $('#scanInfo').textContent = '出错：' + r.error; return; }
    PLAN = r.plan || []; SEL = -1;
    renderPlan();
    const hi = PLAN.filter(x => x.conf === '高').length;
    $('#scanInfo').textContent = `共 ${PLAN.length} 条：高置信 ${hi} 条，需确认 ${PLAN.length - hi} 条`;
    renderSkips(r.state ? r.state.skips : []);
    await loadState();
  } catch (e) {
    $('#scanInfo').textContent = '请求失败：' + e;
  } finally {
    $('#progress').classList.add('hidden');
    $('#progress').classList.remove('indeterminate');
    $('#btnScan').disabled = false;
  }
});

$('#btnReveal').addEventListener('click', () => api('/api/reveal', { path: STATE.inbox }));

function renderSkips(skips) {
  const box = $('#skips');
  if (!skips || !skips.length) { box.classList.add('hidden'); return; }
  box.classList.remove('hidden');
  box.innerHTML = `<strong>被跳过 ${skips.length} 项</strong><ul>` +
    skips.map(s => `<li>${esc(s)}</li>`).join('') + '</ul>';
}

function esc(s) {
  return String(s == null ? '' : s).replace(/[&<>"']/g, c =>
    ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

function renderPlan() {
  const tb = $('#planTable tbody');
  tb.innerHTML = '';
  $('#planEmpty').classList.toggle('hidden', PLAN.length > 0);
  PLAN.forEach(r => {
    const tr = document.createElement('tr');
    if (r.conf !== '高') tr.classList.add('low');
    if (r.index === SEL) tr.classList.add('sel');
    tr.innerHTML =
      `<td><input type="checkbox" ${r.selected ? 'checked' : ''} data-i="${r.index}"></td>` +
      `<td>${esc(r.type)}</td>` +
      `<td class="${r.conf === '高' ? 'conf-high' : 'conf-low'}">${esc(r.conf)}</td>` +
      `<td class="target" title="双击编辑">${esc(r.target)}</td>` +
      `<td class="small dim">${esc(r.note)}</td>`;
    tr.addEventListener('click', (e) => {
      if (e.target.type === 'checkbox') return;
      SEL = r.index; renderPlan(); renderDetail();
    });
    tr.querySelector('input').addEventListener('change', async (e) => {
      r.selected = e.target.checked;
      await api('/api/select', { index: r.index, selected: r.selected });
      updateCount();
    });
    // 双击目标路径就地编辑
    tr.querySelector('.target').addEventListener('dblclick', (e) => {
      e.stopPropagation();
      const td = e.currentTarget;
      const inp = document.createElement('input');
      inp.type = 'text'; inp.value = r.target;
      td.textContent = ''; td.appendChild(inp); inp.focus();
      const commit = async () => {
        const v = inp.value.trim();
        if (v && v !== r.target) {
          const res = await api('/api/target', { index: r.index, target: v });
          if (res.ok) { PLAN = res.plan || []; renderPlan(); renderDetail(); return; }
        }
        renderPlan();
      };
      inp.addEventListener('blur', commit);
      inp.addEventListener('keydown', ev => { if (ev.key === 'Enter') commit(); if (ev.key === 'Escape') renderPlan(); });
    });
    tb.appendChild(tr);
  });
  updateCount();
}

function updateCount() {
  const n = PLAN.filter(x => x.selected).length;
  $('#selCount').textContent = PLAN.length ? `已勾选 ${n} / 共 ${PLAN.length} 条` : '';
  $('#chkAll').checked = PLAN.length > 0 && n === PLAN.length;
}

$('#chkAll').addEventListener('change', async (e) => {
  const r = await api('/api/selectAll', { selected: e.target.checked });
  PLAN = r.plan || []; renderPlan();
});

function renderDetail() {
  const box = $('#detail');
  const r = PLAN.find(x => x.index === SEL);
  if (!r) { box.innerHTML = '<p class="empty">选中左侧某一行，这里会显示海报、简介和候选列表。</p>'; return; }
  if (!r.cands.length) {
    box.innerHTML = `<p class="empty">【${esc(r.type)}】跟随主视频命名，不单独匹配。</p>` +
      `<p class="small mono">${esc(r.target)}</p>`;
    return;
  }
  const cur = r.cands.find(c => c.id === r.candId) || r.cands[0];
  box.innerHTML =
    (cur.poster ? `<img class="poster" src="${esc(cur.poster)}" alt="">` : '') +
    `<h4>${esc(cur.zh)}${cur.orig && cur.orig !== cur.zh ? ' / ' + esc(cur.orig) : ''}</h4>` +
    `<div class="meta">${esc(cur.year)}　·　tmdb-${cur.id}　·　${cur.votes} 票　·　置信度 ${esc(r.conf)}</div>` +
    `<div class="ov">${esc(cur.overview || '（TMDB 上这一条没有简介，点下面的按钮去网页看）')}</div>` +
    `<div class="acts">
       <button id="dOpen">在浏览器打开 TMDB</button>
       <button id="dReveal">源文件位置</button>
     </div>` +
    `<h3>TMDB 候选（${r.cands.length}）</h3>` +
    r.cands.map(c => `
      <div class="cand ${c.id === cur.id ? 'cur' : ''}" data-id="${c.id}">
        <div class="t">${esc(c.zh)}${c.orig && c.orig !== c.zh ? ' / ' + esc(c.orig) : ''}</div>
        <div class="s">${esc(c.year)}　tmdb-${c.id}　${c.votes} 票${c.id === cur.id ? '　← 当前选定' : ''}</div>
      </div>`).join('') +
    `<div class="manual">
       <input id="dManual" type="text" placeholder="粘 TMDB 链接/ID 直接指定，或输关键词重新搜索">
       <button id="dUse">查</button>
     </div>` +
    (r.cands.length === 1
      ? `<p class="small">这一行只有一个候选（TMDB 唯一结果，或名字里已写了 ID）。要换成别的，在上面输框里换个关键词重搜。</p>`
      : '');

  $('#dOpen').addEventListener('click', () => api('/api/openUrl', { url: cur.url }));
  $('#dReveal').addEventListener('click', () => api('/api/reveal', { path: r.fullTarget }));
  box.querySelectorAll('.cand').forEach(el => el.addEventListener('click', async () => {
    const res = await api('/api/pick', { index: r.index, candId: Number(el.dataset.id) });
    if (!res.ok) { alert(res.error); return; }
    PLAN = res.plan || []; renderPlan(); renderDetail();
  }));
  // 输的是链接/ID → 直接指定并改路径；输的是关键词 → 只刷新候选列表，
  // 让用户自己点一个再确认。搜索结果不该未经确认就改路径。
  const useManual = async () => {
    const v = $('#dManual').value.trim();
    if (!v) return;
    $('#scanInfo').textContent = '正在查 TMDB…';
    const res = await api('/api/search', { index: r.index, text: v });
    if (!res.ok) { $('#scanInfo').textContent = ''; alert(res.error); return; }
    PLAN = res.plan || []; renderPlan();
    if (res.mode === 'id' && res.pickId) {
      const done = await api('/api/pick', { index: r.index, candId: res.pickId, manual: true });
      if (!done.ok) { $('#scanInfo').textContent = ''; alert(done.error); return; }
      PLAN = done.plan || []; renderPlan(); renderDetail();
      $('#scanInfo').textContent = `已指定 tmdb-${res.pickId}，${done.changed} 条置为高置信并勾选`;
      return;
    }
    renderDetail();
    $('#scanInfo').textContent = `搜到 ${res.found} 条，候选列表已刷新为 ${res.total} 项 —— 点一个即生效`;
  };
  $('#dUse').addEventListener('click', useManual);
  $('#dManual').addEventListener('keydown', e => { if (e.key === 'Enter') useManual(); });
}

$('#btnExecute').addEventListener('click', async () => {
  const n = PLAN.filter(x => x.selected).length;
  if (!n) { alert('没有勾选任何条目。'); return; }
  if (!confirm(`将移动 ${n} 个文件并归位。\n执行后会生成撤销脚本。\n\n继续？`)) return;
  $('#btnExecute').disabled = true;
  try {
    const r = await api('/api/execute', {});
    if (!r.ok && r.error) {
      alert(r.error + (r.details ? '\n\n' + r.details.slice(0, 15).join('\n') : ''));
      return;
    }
    let msg = `入库 ${r.moved} 个文件。`;
    if (r.undo) msg += `\n撤销脚本: ${r.undo}`;
    if (r.errors && r.errors.length) msg += '\n\n失败:\n' + r.errors.slice(0, 10).join('\n');
    if (r.plexScan) msg += '\n\n' + r.plexScan;
    msg += '\n\n建议接着去「修匹配」跑一次。';
    alert(msg);
    PLAN = []; SEL = -1; renderPlan(); renderDetail();
    $('#scanInfo').textContent = '';
    await loadState();
  } finally { $('#btnExecute').disabled = false; }
});

// ---------------- 修匹配 ----------------
$('#btnFindUnmatched').addEventListener('click', async () => {
  $('#btnFindUnmatched').disabled = true;
  $('#fixEmpty').textContent = '正在查询…';
  try {
    const r = await api('/api/unmatched', {});
    const tb = $('#fixTable tbody'); tb.innerHTML = '';
    if (!r.ok) { $('#fixEmpty').textContent = '出错：' + r.error; return; }
    if (!r.items.length) { $('#fixEmpty').textContent = '很好，没有未匹配的条目。'; return; }
    $('#fixEmpty').textContent = '';
    r.items.forEach(it => {
      const tr = document.createElement('tr');
      tr.innerHTML = `<td>${esc(it.lib)}</td><td>${esc(it.title)} (${esc(it.year)})</td>` +
                     `<td class="conf-high">${esc(it.suggest)}</td><td>${it.count}</td>`;
      tb.appendChild(tr);
    });
  } finally { $('#btnFindUnmatched').disabled = false; }
});

$('#btnFixAll').addEventListener('click', async () => {
  const r = await api('/api/fixmatch', {});
  if (!r.ok) { alert(r.error); return; }
  alert(`成功 ${r.matched} 条，失败 ${r.failed} 条。`);
});

// ---------------- 撤销 ----------------
async function loadUndo() {
  const r = await api('/api/undoList');
  const ul = $('#undoList'); ul.innerHTML = '';
  if (!r.items.length) { ul.innerHTML = '<li class="dim">还没有撤销脚本</li>'; return; }
  r.items.forEach(it => {
    const li = document.createElement('li');
    li.innerHTML = `<span class="grow mono">${esc(it.name)}</span><span class="dim small">${esc(it.time)}</span><button>执行</button>`;
    li.querySelector('button').addEventListener('click', async (e) => {
      e.stopPropagation();
      if (!confirm(`执行 ${it.name}？\n会把那次入库的文件全部移回投放区。`)) return;
      const res = await api('/api/undoRun', { name: it.name });
      $('#undoOut').classList.remove('hidden');
      $('#undoOut').textContent = res.ok ? res.output : ('出错：' + res.error);
      loadUndo();
    });
    ul.appendChild(li);
  });
}
$('#btnUndoRefresh').addEventListener('click', loadUndo);

// ---------------- 设置 ----------------
async function loadConfig() {
  const c = await api('/api/config');
  $('#cfgRoot').value = c.mediaRoot || '';
  $('#cfgAnime').value = c.anime || '';
  $('#cfgTv').value = c.tv || '';
  $('#cfgMovie').value = c.movie || '';
  $('#cfgInbox').value = c.inboxName || '';
  $('#cfgCats').value = (c.categories || []).join(', ');
  $('#cfgPlex').value = c.plexUrl || '';
  $('#cfgPrefs').value = c.plexPrefs || '';
  $('#cfgDataDir').value = c.dataDir || '';
  $('#cfgKey').placeholder = c.hasKey ? '已设置（留空＝保留）' : '必填';
  $('#prefsRow').classList.toggle('hidden', !!c.isWindows);
}

$('#btnGetKey').addEventListener('click', () => api('/api/openUrl', { url: 'https://www.themoviedb.org/settings/api' }));
$('#btnOpenData').addEventListener('click', () => api('/api/reveal', { path: $('#cfgDataDir').value }));

$('#btnSaveCfg').addEventListener('click', async () => {
  const msg = $('#cfgMsg');
  msg.className = 'msg'; msg.textContent = '保存中…';
  const body = {
    mediaRoot: $('#cfgRoot').value.trim(),
    anime: $('#cfgAnime').value.trim(),
    tv: $('#cfgTv').value.trim(),
    movie: $('#cfgMovie').value.trim(),
    inboxName: $('#cfgInbox').value.trim(),
    plexUrl: $('#cfgPlex').value.trim(),
    plexPrefs: $('#cfgPrefs').value.trim(),
    categories: $('#cfgCats').value.split(',').map(s => s.trim()).filter(Boolean),
  };
  const k = $('#cfgKey').value.trim();
  if (k) body.tmdbKey = k;
  if (!body.mediaRoot) { msg.className = 'msg err'; msg.textContent = '媒体库根目录必填。'; return; }
  const r = await api('/api/config', body);
  if (!r.ok) { msg.className = 'msg err'; msg.textContent = r.error; return; }
  msg.className = 'msg ok'; msg.textContent = '已保存，投放区目录也按新配置建好了。';
  $('#cfgKey').value = '';
  await loadConfig();
  await loadState();
});

// ---------------- 目录浏览（服务端列目录）----------------
let browseCur = '';
$('#btnBrowse').addEventListener('click', () => { browseCur = $('#cfgRoot').value.trim(); openBrowse(browseCur); });
$('#browseCancel').addEventListener('click', () => $('#browseModal').classList.add('hidden'));
$('#browseUp').addEventListener('click', async () => {
  const r = await api('/api/browse', { path: browseCur });
  if (r.parent) openBrowse(r.parent); else openBrowse('');
});
$('#browsePick').addEventListener('click', () => {
  if (browseCur) $('#cfgRoot').value = browseCur;
  $('#browseModal').classList.add('hidden');
});

async function openBrowse(path) {
  const r = await api('/api/browse', { path: path || '' });
  if (!r.ok) { alert(r.error); return; }
  browseCur = r.path;
  $('#browseModal').classList.remove('hidden');
  $('#browsePath').textContent = r.path || '（选择一个盘符 / 根目录）';
  const ul = $('#browseList'); ul.innerHTML = '';
  if (!r.dirs.length) { ul.innerHTML = '<li class="dim">这里没有子目录</li>'; }
  r.dirs.forEach(d => {
    const li = document.createElement('li');
    const name = d.replace(/[\\/]$/, '').split(/[\\/]/).pop() || d;
    li.innerHTML = `<span class="grow mono">${esc(name)}</span>`;
    li.addEventListener('click', () => openBrowse(d));
    ul.appendChild(li);
  });
}

/* ---------------- 心跳：让服务端知道页面还开着 ----------------
   服务端默认「没有活跃页面就自己退出」，这样双击图标启动的隐藏进程
   不会一直挂在后台。每 10 秒报一次活，关页面时发一次告别。

   为什么是 10 秒而不是几百毫秒：服务端是单线程 accept 循环，
   高频轮询会让产生连接的速度超过处理速度，把 accept 队列堆满，
   真正的请求拿不到连接槽（实测卡死 40 秒以上）。
   10 秒一次比那个量级低两个数量级，安全。 */
const HEARTBEAT_MS = 10000;
const CLIENT_ID = Math.random().toString(36).slice(2) + Date.now().toString(36);

function beat() {
  fetch('/api/ping', {
    method: 'POST',
    body: JSON.stringify({ id: CLIENT_ID }),
    keepalive: true
  }).catch(() => {});
}
beat();
setInterval(beat, HEARTBEAT_MS);

/* pagehide 比 beforeunload 可靠（手机端、后台标签页都会触发），
   sendBeacon 在页面已经开始卸载时仍能把请求送出去。
   F5 刷新也会走这里 —— 服务端有宽限期，不会因此退出。 */
window.addEventListener('pagehide', () => {
  const payload = JSON.stringify({ id: CLIENT_ID });
  if (navigator.sendBeacon) navigator.sendBeacon('/api/bye', payload);
  else fetch('/api/bye', { method: 'POST', body: payload, keepalive: true }).catch(() => {});
});

loadState();
