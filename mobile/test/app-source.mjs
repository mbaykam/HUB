// Source-contract tests read the whole iPhone app target, not one file, so
// views can move between files without breaking the checks.
import {readFile,readdir} from 'node:fs/promises';

const folder = new URL('../ios/App/App/', import.meta.url);

export async function appSource() {
  const names = (await readdir(folder)).filter(name => name.endsWith('.swift')).sort();
  const files = await Promise.all(names.map(name => readFile(new URL(name, folder), 'utf8')));
  return files.join('\n');
}

/** The text between two declarations, whatever their access level. */
export function between(source, from, to) {
  const start = source.search(new RegExp('(?:private |fileprivate )?' + escape(from)));
  const end = source.slice(start).search(new RegExp('(?:private |fileprivate )?' + escape(to)));
  return start < 0 || end < 0 ? '' : source.slice(start, start + end);
}

const escape = text => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
