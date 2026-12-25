'use strict';
// The order of the file browser. Kept free of the page so the shared tests (test/golden.js) can run it.

const KIND_EXTENSIONS = {
  Photo: ['JPG', 'JPEG', 'HEIC', 'HEIF', 'PNG', 'GIF', 'WEBP', 'DNG', 'AVIF', 'BMP', 'TIF', 'TIFF'],
  Video: ['MOV', 'MP4', 'M4V', '3GP', 'MKV', 'WEBM', 'AVI'],
  Audio: ['MP3', 'M4A', 'AAC', 'WAV', 'OGG', 'OPUS', 'FLAC', 'AMR', 'M4R'],
};
function fileKind(e) {
  if (e.isDirectory) return 'Folder';
  const m = /.\.([^.]+)$/.exec(e.name);
  if (!m) return 'File';
  const ext = m[1].toUpperCase();
  return `${Object.keys(KIND_EXTENSIONS).find((k) => KIND_EXTENSIONS[k].includes(ext)) || 'File'} · ${ext}`;
}

/// `listed` is a folder as the device's listing gives it: folders first, each part by name. Folders stay first, and equal items
/// stay in name order. Folders have no size or kind of their own, so those leave them by name.
function sortFiles(listed, field, ascending) {
  const folders = listed.filter((e) => e.isDirectory), files = listed.filter((e) => !e.isDirectory);
  const order = (list, key, missing) => list.map((e) => [key(e), e]).sort(([a], [b]) => {
    if (a === b) return 0;
    if (a === missing) return 1;
    if (b === missing) return -1;
    return (a < b) === ascending ? -1 : 1;
  }).map(([, e]) => e);
  if (field === 'size') return [...folders, ...order(files, (e) => e.size)];
  if (field === 'date') return [...order(folders, (e) => e.stamp, 0), ...order(files, (e) => e.stamp, 0)];
  if (field === 'kind') return [...folders, ...order(files, fileKind)];
  return ascending ? [...folders, ...files] : [...folders.reverse(), ...files.reverse()];
}
