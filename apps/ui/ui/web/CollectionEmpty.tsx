import type { AppViewState } from "../../src/App";
import { contentTypeLabels, noteFilterEmptyTitles } from "../../src/note-filter-labels";
import { CreateButton } from "../business/CreateButton";
import { EmptyIllustration } from "../business/EmptyIllustration";
import { MobileEmptyState } from "../business/MobileEmptyState";
import { Button } from "../components/button";
import { Empty, EmptyContent, EmptyDescription, EmptyHeader, EmptyMedia, EmptyTitle } from "../components/empty";
import { DocumentIcon } from "../icons";

export function CollectionEmpty({ state: s }: { state: AppViewState }) {
  const pinned = s.collection.home?.tab === "pinned";
  const contentType = s.collection.filters?.contentType;
  const typeTitle = contentType === "text" ? `暂无${contentTypeLabels.text}` : contentType && `暂无${contentTypeLabels.image}笔记`;
  const typeDetail = "切换到全部类型，浏览其他笔记。";
  const filtered = Boolean(s.sidebar.tag || s.collection.filters?.activeTags.length || (contentType && s.sidebar.quickFilter) || (s.collection.filters?.quickFilters.length ?? 0) > 1);
  const filter = s.sidebar.quickFilter;
  const title = s.status?.indexing ? "笔记正在陆续载入" : pinned ? "把常用笔记固定在这里" : filtered ? "没有找到相关笔记" : filter ? noteFilterEmptyTitles[filter] : typeTitle || "记下第一条笔记";
  const description = s.status?.indexing ? "已读取的笔记可以打开，也可以新建笔记继续记录。" : pinned ? "在笔记详情右上角点击大头钉，即可固定到主页。" : filtered ? "可以调整筛选条件，或查看所有笔记。" : filter === "images" ? "在笔记中插入图片后，会自动出现在这里。" : filter === "links" ? "在笔记中添加网址后，会自动出现在这里。" : filter === "untagged" ? "当前笔记都已有标签，新的无标签笔记会出现在这里。" : contentType ? typeDetail : "一句想法、一段发现，不必想好标题。";
  const actions = pinned ? <Button variant="raised" onClick={() => void s.onNavigate("notes")}>浏览笔记</Button> : contentType || filter || filtered ? <Button variant="raised" onClick={() => void s.onNavigate("notes")}>查看所有笔记</Button> : s.isMobile ? <Button variant="raised" disabled={!s.canCreate} onClick={() => void s.onNew()}>新建笔记</Button> : <CreateButton disabled={!s.canCreate} onClick={() => void s.onNew()}>新建笔记</CreateButton>;
  if (s.isMobile && !s.status?.indexing) {
    const detail = pinned ? "点笔记右上角的大头钉即可固定。" : filtered ? "试试其他筛选条件。"
      : filter === "images" ? "插入图片的笔记会显示在这里。" : filter === "links" ? "添加网址的笔记会显示在这里。"
      : filter === "untagged" ? "未加标签的笔记会显示在这里。" : contentType ? typeDetail : "写下一句话就能开始。";
    return <MobileEmptyState kind={pinned ? "rail" : "drawer"} title={title} description={detail}>{actions}</MobileEmptyState>;
  }
  return <Empty className="ui-note-empty border"><EmptyHeader>{s.status?.indexing ? <EmptyMedia variant="icon"><DocumentIcon aria-hidden="true" /></EmptyMedia> : <EmptyIllustration kind={pinned ? "rail" : "drawer"} />}<EmptyTitle>{title}</EmptyTitle><EmptyDescription>{description}</EmptyDescription></EmptyHeader><EmptyContent>{actions}</EmptyContent></Empty>;
}
