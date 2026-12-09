import { contentTypePropertyKey, type PropertyChange } from '@memocard/contracts';
import { parseDate } from './browser-files';
import { normalizePropertyTag, propertyTags } from './inline-tags';
import { invalid, propertySource, reserved, tagProperty, validOptions } from './note-properties';
import { validPropertyDate as date } from './property-dates';
import { validPropertyImage } from './property-image';
import { validPropertyNumber } from './property-numbers';
import { listAsMultiSelect } from './property-type-change';

export function patchProperty(source: string, change: PropertyChange, updatedAt?: string, retainedValues?: string[], editingCreationTime = false): string {
  const parsed = propertySource(source);
  const name = change.name?.trim();
  const contentType = name === contentTypePropertyKey;
  const systemValue = contentType || editingCreationTime;
  if (contentType) {
    const validChange = change.remove ? change.value === undefined && change.type === undefined
      : change.type === 'text' && (change.value === 'text' || change.value === 'image');
    if (!validChange || change.create || change.definition || change.renameTo !== undefined || change.copyFrom !== undefined || change.options) invalid('内容类型无效。');
  }
  if (!name || name.length > 100 || [...name].some(character => character.charCodeAt(0) < 32) || (reserved.has(name) && name !== 'tags' && !systemValue)) invalid('属性名为空、过长或属于系统保留字段。');
  if (!parsed.writable) invalid('此 YAML 使用高级语法，请在源文件中编辑。');
  const existing = parsed.entries.find(entry => entry.property.name === name);
  if (contentType && existing && !(existing.property.type === 'text' && ['memocard:text', 'memocard:image'].includes(String(existing.property.value)))) {
    invalid('内容类型字段与现有 YAML 属性冲突。');
  }
  if (change.create && existing) invalid('属性已存在。');
  if (!change.create && !existing && name !== 'tags' && !systemValue) invalid('属性已被移除，请重新加载。');
  if (name === 'tags' ? !tagProperty(parsed).editable : !systemValue && existing && !existing.property.editable) invalid('此属性只能在源文件中编辑。');
  const copied = parsed.entries.find(entry => entry.property.name === change.copyFrom);
  if (change.copyFrom !== undefined && (!change.create || change.remove || change.renameTo !== undefined || change.definition || reserved.has(name) || reserved.has(change.copyFrom) || !copied?.property.editable)) invalid('只能复制当前笔记中可编辑的自定义属性。');
  const original = copied?.property ?? existing?.property;
  let replacement: string[] = [];
  if (editingCreationTime) {
    if (existing) {
      try { parseDate(existing.property.value); }
      catch { invalid('已有创建时间字段格式无效，请检查源文件。'); }
    }
    const comment = existing ? /\s+#.*$/.exec(parsed.lines[existing.start]!)?.[0] : '';
    replacement = [`${JSON.stringify(name)}: ${JSON.stringify(change.value)}${comment ?? ''}`];
  } else if (change.renameTo !== undefined) {
    const target = change.renameTo.trim();
    if (!existing || reserved.has(name) || change.create || change.remove || change.type !== undefined || change.value !== undefined || change.options !== undefined) invalid('重命名只能修改自定义属性名称。');
    if (!target || target.length > 100 || [...target].some(character => character.charCodeAt(0) < 32) || reserved.has(target)) invalid('属性名为空、过长或属于系统保留字段。');
    if (target !== name && parsed.entries.some(entry => entry.property.name === target)) invalid('属性已存在。');
    const key = /^(?:"(?:\\.|[^"\\])*"|'(?:''|[^'])*'|.+?)([ \t]*:(?:[ \t].*|$))$/.exec(parsed.lines[existing!.start]!);
    if (!key) invalid('此属性名请在源文件中编辑。');
    replacement = parsed.lines.slice(existing!.start, existing!.end);
    replacement[0] = JSON.stringify(target) + key![1];
  } else if (!change.remove) {
    const { type } = change;
    let { value } = change;
    if (contentType) value = `memocard:${value}`;
    if (name === 'tags') {
      if (type !== 'list' || !Array.isArray(value) || !value.every(item => typeof item === 'string' && normalizePropertyTag(item))) invalid('标签需为有效名称列表，不能包含空格、空值或纯数字。');
      value = propertyTags(value);
    }
    if (type === 'list' && name !== 'tags') invalid('文本列表已合并为多选。');
    if (type === 'checkbox' ? typeof value !== 'boolean' : ['list','multiSelect'].includes(type ?? '') ? !Array.isArray(value) || !value.every(item => typeof item === 'string') : !['text', 'number', 'date', 'select', 'image'].includes(type ?? '') || typeof value !== 'string') invalid('属性值与类型不匹配。');
    if (type === 'image' && !validPropertyImage(value as string)) invalid('图片属性需为笔记库中的图片路径。');
    if (type === 'number' && value !== '' && !validPropertyNumber(value as string)) invalid('请输入有效数字。');
    const options = change.options ?? (original ? listAsMultiSelect(original).options : undefined) ?? (type === 'multiSelect' && Array.isArray(value) ? listAsMultiSelect({name,type:'list',value,editable:true}).options : undefined) ?? [];
    if (type === 'select' || type === 'multiSelect') {
      const values = Array.isArray(value) ? value : value === '' ? [] : [value];
      // Renames supply values mapped from the verified source; copies read their source above.
      const previous = [...retainedValues ?? (Array.isArray(original?.value) ? original.value : [])];
      const retained = type === 'multiSelect' && (retainedValues !== undefined || ['list','multiSelect'].includes(original?.type ?? ''));
      const seen = new Set<unknown>();
      if (!validOptions(options) || !values.every(item => {
        const index = previous.indexOf(item as string);
        if (retained && index !== -1) { previous.splice(index,1); seen.add(item); return true; }
        if (seen.has(item) || !options.some(option => option.name === item)) return false;
        seen.add(item); return true;
      })) invalid('选项无效、重复或尚未创建。');
    }
    if (type === 'date' && value !== '' && !date(value as string)) invalid('请输入有效日期。');
    if (JSON.stringify(value).length > 65536) invalid('属性值过长。');
    replacement = [`${JSON.stringify(name)}: ${type === 'date' ? value === '' ? 'null # memocard:type=date' : JSON.stringify(value) : type === 'number' ? value === '' ? 'null # memocard:type=number' : `${value} # memocard:type=number` : JSON.stringify(value)}${type === 'select' || type === 'multiSelect' ? ` # memocard:choice=${JSON.stringify({type,options})}` : type === 'image' ? ' # memocard:type=image' : type === 'text' && date(value as string) ? ' # memocard:type=text' : ''}`];
  }
  const newline = source.includes('\r\n') ? '\r\n' : '\n';
  if (existing) parsed.lines.splice(existing.start, existing.end - existing.start, ...replacement);
  else { if (parsed.yaml) parsed.lines.push(...replacement); else parsed.lines = replacement; }
  let yaml = parsed.lines.join(newline);
  if (updatedAt) {
    // The legacy system timestamp is the only other field this operation changes.
    const current = propertySource(`---${newline}${yaml}${newline}---${newline}`);
    const timestamp = current.entries.find(entry => entry.property.name === 'updatedAt');
    if (timestamp) { current.lines.splice(timestamp.start, timestamp.end - timestamp.start, `updatedAt: ${JSON.stringify(updatedAt)}`); yaml = current.lines.join(newline); }
  }
  const header = `${parsed.match?.[1] ?? (source.startsWith('\uFEFF') ? '\uFEFF' : '')}---${newline}${yaml}${newline}---${newline}`;
  const result = header + source.slice(parsed.match?.[0].length ?? (source.startsWith('\uFEFF') ? 1 : 0));
  propertySource(result);
  return result;
}
