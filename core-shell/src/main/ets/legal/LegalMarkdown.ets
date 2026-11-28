export interface LegalBlock {
  kind: string;
  text: string;
}

/** 协议正文的最小 Markdown 解析：只处理标题、列表、段落，够用且不引入依赖。 */
export function parseLegalMarkdown(md: string): LegalBlock[] {
  const out: LegalBlock[] = [];
  const lines = md.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim().replace(/\*\*/g, '').replace(/`/g, '');
    if (i === 0 && line.startsWith('# ')) {
      continue;
    }
    if (line.length === 0 || line === '---') {
      if (out.length > 0 && out[out.length - 1].kind !== 'gap') {
        out.push({ kind: 'gap', text: '' });
      }
      continue;
    }
    if (line.startsWith('### ')) {
      out.push({ kind: 'h3', text: line.substring(4) });
    } else if (line.startsWith('## ')) {
      out.push({ kind: 'h2', text: line.substring(3) });
    } else if (line.startsWith('- ')) {
      out.push({ kind: 'li', text: line.substring(2) });
    } else {
      out.push({ kind: 'p', text: line });
    }
  }
  return out;
}
