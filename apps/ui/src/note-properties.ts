import { contentTypePropertyKey, creationTimePropertyKey, photoOrderPropertyKey } from '@memocard/contracts';
import { isMap, isScalar, isSeq, parseDocument } from 'yaml';
import type { NoteProperties, NoteProperty, PropertyType, PropertyOption } from '@memocard/contracts';
import { BrowserVaultError } from './browser-files';
import { normalizePropertyTag, propertyTags } from './inline-tags';
import { validPropertyImage } from './property-image';
import { validPropertyDate } from './property-dates';
import { validPropertyNumber } from './property-numbers';

const choiceColors = new Set(['default','brown','orange','yellow','green','blue','purple','pink','red']);
export function validOptions(value: unknown): value is PropertyOption[] {
  return Array.isArray(value) && value.length <= 200 && value.every(option => option && typeof option.name === 'string' && option.name === option.name.trim() && option.name.length > 0 && option.name.length <= 100 && ![...option.name].some(character => character.charCodeAt(0) < 32) && choiceColors.has(option.color)) && new Set(value.map(option => option.name)).size === value.length;
}
export const reserved = new Set(['id', 'createdAt', 'updatedAt', 'deletedAt', 'tags', contentTypePropertyKey, creationTimePropertyKey, photoOrderPropertyKey]);
export const invalid = (message: string): never => { throw new BrowserVaultError('INVALID_PROPERTY', message); };
const date = validPropertyDate;
export function propertySource(source: string) {
  const match = /^(\uFEFF)?---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(source);
  const yaml = match?.[2] ?? '';
  const doc = parseDocument(yaml, { schema: 'yaml-1.1', uniqueKeys: true, prettyErrors: false });
  if (doc.errors.length || (doc.contents && !isMap(doc.contents) && !(isScalar(doc.contents) && doc.contents.value === null))) invalid('无法安全读取 YAML 属性。');
  const lines = yaml.replace(/\r\n/g, '\n').split('\n');
  const pairs = isMap(doc.contents) ? doc.contents.items : [];
  if (pairs.some(pair => !isScalar(pair.key) || typeof pair.key.value !== 'string')) invalid('属性名必须是字符串。');
  const starts = pairs.map(pair => {
    const offset = (pair.key as {range?:number[]}).range?.[0] ?? -1;
    return { line: yaml.slice(0, offset).split('\n').length - 1, column: offset - (yaml.lastIndexOf('\n', offset - 1) + 1) };
  });
  // Anchors, aliases, explicit tags and flow mappings require source-mode editing.
  const syntax = yaml.replace(/"(?:\\.|[^"\\])*"|'(?:''|[^'])*'/g, '""');
  const writable = !/(?:^|[\s:[,{])[&*!][^\s]+/m.test(syntax) && starts.every(item => item.column === 0) && (!doc.contents || (isScalar(doc.contents) && doc.contents.value === null) || (isMap(doc.contents) && !doc.contents.flow));
  const entries = pairs.map((pair, index) => {
    const name = String((pair.key as {value:unknown}).value);
    const node = pair.value;
    let type: PropertyType | 'unsupported' = 'unsupported';
    let value: NoteProperty['value'] = '复杂 YAML 值';
    if (isScalar(node) && !['BLOCK_LITERAL', 'BLOCK_FOLDED'].includes(node.type ?? '')) {
      if (node.value === null && /:\s*null\s+#\s*memocard:type=date\s*$/.test(lines[starts[index]!.line] ?? '')) { type = 'date'; value = ''; }
      else if (node.value === null && node.comment?.trim() === 'memocard:type=number') { type = 'number'; value = ''; }
      else if (typeof node.value === 'boolean') { type = 'checkbox'; value = node.value; }
      else if (typeof node.value === 'number' && node.source && validPropertyNumber(node.source)) { type = 'number'; value = node.source; }
      else if (typeof node.value === 'string') { value = node.value; type = date(value) && node.comment?.trim() !== 'memocard:type=text' ? 'date' : 'text'; }
      else if (node.value instanceof Date && node.source && date(node.source)) { type = 'date'; value = node.source; }
      else value = node.source ?? String(node.value ?? '');
    } else if (isSeq(node) && node.items.every(item => isScalar(item) && typeof item.value === 'string')) {
      type = 'list'; value = node.items.map(item => (item as {value:string}).value);
    }
    let options: PropertyOption[] | undefined;
    if (node?.comment?.trim() === 'memocard:type=number' && type !== 'number') type = type === 'text' && validPropertyNumber(value as string) ? 'number' : 'unsupported';
    if (node?.comment?.trim() === 'memocard:type=image') type = type === 'text' && validPropertyImage(value as string) ? 'image' : 'unsupported';
    const metadata = /^memocard:choice=(.*)$/.exec(node?.comment?.trim() ?? '');
    if (metadata) {
      let choice;
      try { choice = JSON.parse(metadata[1]!); } catch { /* Invalid metadata stays read-only. */ }
      if (choice && ['select','multiSelect'].includes(choice.type) && validOptions(choice.options) && (choice.type === 'select' ? (type === 'text' || type === 'date') && (value === '' || choice.options.some((option:PropertyOption) => option.name === value)) : type === 'list')) { type = choice.type; options = choice.options; }
      else type = 'unsupported';
    }
    let end = starts[index + 1]?.line ?? lines.length;
    while (end > starts[index]!.line + 1 && /^(?:\s*#.*|\s*)$/.test(lines[end - 1]!)) end--;
    return { property: { name, type, value, editable: writable && type !== 'unsupported' && !reserved.has(name), ...(options ? {options} : {}) }, start: starts[index]!.line, end };
  });
  return { match, yaml, lines, entries, writable };
}
export function tagProperty(parsed: ReturnType<typeof propertySource>): NoteProperty {
  const existing = parsed.entries.find(entry => entry.property.name === 'tags')?.property;
  const values = existing ? Array.isArray(existing.value) ? existing.value : [existing.value] : [];
  const valid = !existing || (['text', 'list'].includes(existing.type) && values.every(value => typeof value === 'string' && normalizePropertyTag(value)));
  return { name:'tags', type:valid ? 'list' : 'unsupported', value:valid ? propertyTags(values) : existing!.value, editable:parsed.writable && valid };
}
export function readProperties(source: string, contentHash: string): NoteProperties {
  const parsed = propertySource(source);
  return { properties: parsed.entries.filter(entry => !reserved.has(entry.property.name)).map(entry => entry.property), tagProperty:tagProperty(parsed), contentHash, writable: parsed.writable };
}
