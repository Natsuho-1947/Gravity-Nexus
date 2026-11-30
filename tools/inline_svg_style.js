// GNX: Illustrator SVG -> ArkUI 兼容 SVG（v2）
// 1) <style> 类内联为属性  2) display:none 的整个子树（配对 <g>/</g>）完整删除  3) 清理空组
// 用法: node tools/inline_svg_style.js <input.svg> <output.svg>
const fs = require('fs');
const [input, output] = process.argv.slice(2);
if (!input || !output) { console.error('usage: node inline_svg_style.js <in> <out>'); process.exit(1); }
let src = fs.readFileSync(input, 'utf8');

// 1. 解析 <style> 块
const styleMatch = src.match(/<style[^>]*>([\s\S]*?)<\/style>/);
if (!styleMatch) { console.error('no <style> block'); process.exit(1); }
const classMap = {};
for (const m of styleMatch[1].matchAll(/\.([A-Za-z0-9_\-]+)\s*\{([^}]*)\}/g)) {
  const decls = {};
  for (const d of m[2].split(';')) {
    const i = d.indexOf(':');
    if (i > 0) decls[d.slice(0, i).trim()] = d.slice(i + 1).trim();
  }
  classMap[m[1]] = decls;
}
src = src.replace(styleMatch[0], '');
src = src.replace(/\s*style\s*=\s*"enable-background[^"]*"/, '');

// 2. 逐标签扫描：display:none -> 删除整个子树；其余 class 内联
function classDecls(clsAttr) {
  const out = [];
  for (const c of clsAttr.trim().split(/\s+/)) if (classMap[c]) out.push(classMap[c]);
  return out;
}
function isHidden(clsAttr) {
  return classDecls(clsAttr).some(d => d.display === 'none');
}
function inline(clsAttr) {
  let attrs = '';
  for (const d of classDecls(clsAttr)) {
    for (const [k, v] of Object.entries(d)) {
      if (k === 'display') continue; // inline/none 已分别处理
      attrs += ` ${k}="${v}"`;
    }
  }
  return attrs;
}
let out = '';
let i = 0, removedSubtrees = 0, inlinedCount = 0;
while (i < src.length) {
  const lt = src.indexOf('<', i);
  if (lt < 0) { out += src.slice(i); break; }
  out += src.slice(i, lt);
  const gt = src.indexOf('>', lt);
  if (gt < 0) { out += src.slice(lt); break; }
  const tag = src.slice(lt, gt + 1);
  const selfClose = tag.endsWith('/>');
  const nameM = tag.match(/^<\s*([a-zA-Z:]+)/);
  const name = nameM ? nameM[1] : '';
  if (name === '!--') { out += tag; i = gt + 1; continue; } // 注释原样保留
  if (name === '?') { out += tag; i = gt + 1; continue; }   // <?xml ...?>
  const clsM = tag.match(/\sclass\s*=\s*"([^"]*)"/);
  const hidden = clsM && isHidden(clsM[1]);
  if (hidden) {
    if (selfClose) { i = gt + 1; removedSubtrees++; continue; }
    // 找配对闭合标签（同名标签可嵌套，单向扫描）
    let depth = 1, j = gt + 1;
    const re = new RegExp('<\\s*' + name + '(?=[\\s>])|<\\/\\s*' + name + '\\s*>', 'g');
    re.lastIndex = j;
    let m;
    while ((m = re.exec(src))) {
      depth += m[0][1] === '/' ? -1 : 1;
      if (depth === 0) { j = re.lastIndex; break; }
    }
    if (depth !== 0) throw new Error('unbalanced tag ' + name);
    i = j; removedSubtrees++;
    continue;
  }
  // 存活：内联 class
  if (clsM) {
    const newTag = tag.replace(/\sclass\s*=\s*"[^"]*"/, inline(clsM[1]));
    out += newTag; inlinedCount++;
  } else {
    out += tag;
  }
  i = gt + 1;
}
// 3. 清理空 <g .../> 与 <g></g>（删子树后可能残留）
let result = out.replace(/<g\b[^><]*\/>/g, '');
for (let n = 0; n < 5; n++) result = result.replace(/<g\b[^><]*>\s*<\/g>/g, '');
// 压缩连续空行
result = result.replace(/\n\s*\n\s*\n/g, '\n\n');
fs.writeFileSync(output, result);
console.log(`done: inlined=${inlinedCount} removedSubtrees=${removedSubtrees} -> ${output}`);
