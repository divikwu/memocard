import type { Note, NoteQuery } from "@memocard/contracts";
import { noteQuickFilters } from "../src/note-filters";

const gallerySamples = [
  { title: "今天的三件小事", body: "- [ ] 整理桌面上的笔记\n- [ ] 完成画廊布局的检查\n- [x] 出门走一走", tags: ["生活", "工作/设计"] },
  { title: "让内容成为界面的主角", body: "## 关于留白\n\n合适的留白让不同信息自然分组。标题给出方向，正文提供线索，标签帮助我们再次找到它。\n\n先把最重要的内容摆清楚，再决定需要多少装饰。", tags: ["工作/设计/界面"] },
  { title: "周末去海边", body: "找一条人少的路，带相机和一本书。\n\n- 早上出发\n- 午后喝咖啡\n- 日落前散步", tags: ["旅行", "生活"] },
  { title: "产品观察：记录应该足够轻松", body: "打开就能写，不需要先决定标题和分类。\n\n当一段内容值得留下时，再补充细节。好的工具应该能接住还没成形的想法。", tags: ["产品", "工作/设计"] },
  { title: "读书摘记", body: "> 注意力在哪里，生活就在哪里。\n\n读到这句话时，想起最近一直搁置的散步计划。每天留一点不被消息打断的时间。", tags: ["阅读", "生活"] },
  { title: "一闪而过的想法", body: "把零散的灵感收进同一个地方。", tags: [] },
  { title: "响应式画廊：从窄屏到超宽屏的内容组织与卡片布局观察", body: "观察同一组内容在不同窗口宽度下的变化：\n\n1. 标题始终与卡片左边缘对齐\n2. 列数根据实际可用宽度变化\n3. 少量内容也保持清晰的节奏\n4. 长标题不影响整行卡片的高度", tags: ["工作/设计/界面", "技术", "产品"] },
  { title: "下周工作清单", body: "- [ ] 补齐不同尺寸的页面截图\n- [ ] 复查键盘打开笔记\n- [ ] 检查标签筛选\n- [ ] 整理设计反馈\n- [ ] 记录待跟进的问题", tags: ["工作", "工作/设计"] },
  { title: "Markdown 小技巧", body: "用 **加粗** 标记重点，用列表整理思路。\n\n```css\ngrid-template-columns: repeat(auto-fill, minmax(320px, 1fr));\n```\n\n格式服务于阅读。", tags: ["技术"] },
  { title: "咖啡与一个安静的下午", body: "窗边的光慢慢移到桌面上。今天不赶时间，只想把最近想到的事情写下来。", tags: ["生活"] },
  { title: "关于笔记的回访", body: "一条笔记的价值不止在写下的那一刻。\n\n它可以成为下一次思考的起点，也可以只是帮我们记住当时的感受。\n\n保持简洁的预览，让回访不需要重新读完整篇内容。", tags: ["产品", "阅读"] },
  { title: "", body: "", tags: [] },
];

export function galleryNotes(base: Note): Note[] {
  return gallerySamples.map(({ title, body, tags }, index) => ({
    ...base,
    id: `aaaaaaaa-bbbb-4ccc-8ddd-${String(index + 1).padStart(12, "0")}`,
    relativePath: `notes/模拟笔记-${index + 1}.md`,
    createdAt: new Date(Date.parse(base.createdAt) - index * 86400000).toISOString(),
    title,
    body: tags.length ? `${body}\n\n${tags.map(tag => "#" + tag).join(" ")}` : body,
    tags: [...tags],
  }));
}

export function filterGalleryNotes(notes: Note[], { query = "", tags = [], tagMatch, exactTags, quickFilter, quickFilters = quickFilter ? [quickFilter] : [] }: NoteQuery): Note[] {
  const text = query.trim().normalize("NFC").toLowerCase();
  return notes.filter(note => {
    const matchesTag = (tag: string) => note.tags.some(value => value === tag || (!exactTags && value.startsWith(tag + "/")));
    return `${note.title ?? ""}\n${note.body}`.normalize("NFC").toLowerCase().includes(text)
      && (!tags.length || (tagMatch === "any" ? tags.some(matchesTag) : tags.every(matchesTag)))
      && (!quickFilters.length || noteQuickFilters(note).some(filter => quickFilters.includes(filter)));
  });
}
