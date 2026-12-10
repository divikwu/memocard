// Keep specific file names, partial results and unfamiliar causes intact.
const conciseMessages:Record<string,string> = {
  '操作暂未完成。内容仍保留在编辑器中，请稍后重试。':'操作超时，请重试。',
  '此页面的本机 Web 授权已失效。请重新打开本机 Web；编辑中的内容仍保留在此页面。':'访问授权已失效，编辑内容仍在此页。',
  '文件操作未完成，请检查目录权限和文件可用性。':'文件读写失败，请检查权限和文件状态。',
  '部分文件尚不可读取，暂时无法确认此笔记。':'笔记文件暂时无法读取，请稍后重试。',
  '本机草稿暂时无法保存，请检查本机目录权限和可用空间。':'草稿未保存，请检查本机权限和剩余空间。',
  '文件已在其他位置修改，原文未被覆盖。请保留草稿并重新读取。':'文件已被外部修改，未覆盖原文。可另存副本或重新加载。',
  '原文件已移除，不能从旧缓存恢复。':'原文件已移除，可将当前内容另存副本。',
  '文件存在未解决的 iCloud 版本冲突，原版本均已保留。':'iCloud 文件版本冲突，原版本已保留。请先处理冲突或另存副本。',
  '保存事务期间文件被外部修改，事务记录和草稿已保留，请先处理恢复记录。':'文件被外部修改，恢复受阻。草稿和恢复记录已保留，请先处理恢复记录。',
  '草稿已变化，请重新查看后再选择是否提醒。':'草稿已更新，请刷新列表后重试。',
};

export function errorMessage(error:unknown):string {
  return formatErrorMessage(error instanceof Error ? error.message : '操作未完成，请重试。');
}

export function formatErrorMessage(message:string):string {
  return conciseMessages[message] ?? message.replace('无法无损转换。笔记库未修改，请先保留或调整原值。','转换会丢失值，笔记库未修改。请先调整原值。');
}
