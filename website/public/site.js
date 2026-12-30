'use strict';
const $ = (selector) => document.querySelector(selector);
const $$ = (selector) => document.querySelectorAll(selector);
const labels = {
  crop: '裁剪工具正在给样刊的第 1、3、4 页去白边',
  compress: '对比压缩前后画质和实际文件体积',
  reader: '在 PDF 阅读窗口拖选文字，添加高亮、笔记或发起讨论'
};
for (const tab of $$('.tab')) tab.addEventListener('click', () => {
  const name = tab.dataset.panel;
  for (const t of $$('.tab')) t.setAttribute('aria-pressed', String(t === tab));
  for (const p of $$('[data-detail]')) p.hidden = p.dataset.detail !== name;
  const shot = $('#feature-shot');
  shot.src = 'assets/' + name + '.png';
  shot.alt = labels[name];
  shot.parentNode.href = shot.src;
  shot.parentNode.dataset.full = name;
});
const zoom = $('#zoom');
for (const a of $$('[data-full]')) a.addEventListener('click', event => {
  if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
  event.preventDefault();
  const img = zoom.querySelector('img');
  img.src = a.href;
  img.alt = a.querySelector('img').alt;
  zoom.showModal();
});
for (const dialog of $$('dialog')) {
  dialog.querySelector('.close').addEventListener('click', () => dialog.close());
  dialog.addEventListener('click', e => {
    if (e.target !== dialog) return;
    const r = dialog.getBoundingClientRect();
    if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) dialog.close();
  });
}
zoom.querySelector('img').addEventListener('click', () => zoom.close());
$('#copy-digest').addEventListener('click', async event => {
  const b = event.currentTarget;
  try {
    await navigator.clipboard.writeText($('#digest').textContent);
    b.textContent = '已复制';
    setTimeout(() => {b.textContent = '复制校验值';}, 2200);
  } catch {
    getSelection().selectAllChildren($('#digest'));
    b.textContent = '已选中，请手动复制';
  }
});
function reveal() {
  if (location.hash === '#privacy') $('#privacy').open = true;
}
addEventListener('hashchange', reveal);
reveal();
