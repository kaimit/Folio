// Only these four excerpts from the sample bundled with Folio are used in preview.
export const samples = [
  {title:'潮汐之间 · 第 1 页', tag:'海岸手记',content:'离开车站往东走，穿过最后一排白色小屋，就能看见海。这里的路没有编号，灯塔是最醒目的路标。'},
  {title:'追着光走 · 第 2 页',tag:'海岸手记',content:'沙滩上的脚印像一排断开的逗号，在第一道浪花里慢慢消失。岸边的船还没醒，桅杆却已接住了今天的第一束光。'},
  {title:'把声音画下来 · 第 3 页',tag:'观察练习',content:'把自己画在纸的中心。用线条的长短和粗细记录远近与强弱。'},
  {title:'给未来的明信片 · 第 4 页',tag:'观察练习',content:'记下一件今天才注意到的小事，寄给一年后的自己。'}
];
export function filterClips(items,search='',category='') {
  const term=search.trim().toLowerCase();
  return items.filter(c=>(!category || (c.tag || '未分类')===category) &&
    [c.title,c.content,c.tag].join(' ').toLowerCase().includes(term));
}

export function markdown(items) {
  // Code blocks keep the exact note content, including line breaks and pasted markup.
  const heading=str=>str.replace(/[\r\n]+/g,' ').replace(/[\\\[\]<>*_\x60#&~]/g,ch=>'\\'+ch);
  return '# Folio 摘录\n\n' + items.map(c=>{
    const timestamp=c.modified ? ' · ' + new Date(c.modified).toISOString().slice(0,10) : '';
    const note=c.content.replace(/\r\n?/g,'\n').split('\n').map(line=>'    '+line).join('\n');
    return '## ' + heading(c.title) + '\n\n' + heading(c.tag || '未分类') + timestamp + '\n\n' + note.trimEnd();
  }).join('\n\n---\n\n')+'\n';
}
