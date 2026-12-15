module media

import common

import os
import rand
import strings

// list-wallpapers <dir> [random]

struct WallItem {
mut:
	path      string
	name      string
	thumb     string
	mtime     i64
	needs_gen bool
}

fn cache_key_hex(input string) string {
	mut h1 := u64(14695981039346656037)
	mut h2 := u64(1099511628211)
	for c in input.bytes() {
		h1 ^= u64(c)
		h1 *= u64(1099511628211)
		h2 = (h2 ^ u64(c)) * u64(14695981039346656037) + u64(0x9e3779b97f4a7c15)
	}
	return pad_hex(h1, 16) + pad_hex(h2 & 0xffff, 4)
}

fn pad_hex(v u64, width int) string {
	mut h := v.hex()
	for h.len < width {
		h = '0' + h
	}
	return h
}

fn wall_thumb_dir() string {
	xdg := os.getenv('XDG_CACHE_HOME')
	dir := if xdg == '' {
		os.join_path(common.expand_home('~'), '.cache', 'dshell', 'wall-thumbs')
	} else {
		os.join_path(xdg, 'dshell', 'wall-thumbs')
	}
	os.mkdir_all(dir, mode: 0o755) or {}
	return dir
}

fn collect_files(root string, mut out []string) {
	names := os.ls(root) or { return }
	for name in names {
		p := os.join_path(root, name)
		if os.is_link(p) {
			continue
		}
		if os.is_dir(p) {
			collect_files(p, mut out)
		} else {
			out << p
		}
	}
}

fn generate_thumb(src string, dst string, tool string) bool {
	tmp := dst + '.tmp.${os.getpid()}.jpg'
	mut argv := []string{}
	if tool == 'magick' || tool == 'convert' {
		argv = [tool, src + '[0]', '-auto-orient', '-thumbnail', '320x180^', '-gravity', 'center',
			'-extent', '320x180', '-strip', '-quality', '82', 'JPG:' + tmp]
	} else if tool == 'ffmpeg' {
		argv = ['ffmpeg', '-y', '-v', 'error', '-i', src, '-frames:v', '1', '-vf',
			'scale=320:180:force_original_aspect_ratio=increase,crop=320:180', '-q:v', '4', tmp]
	} else {
		return false
	}
	common.capture_timeout(argv, 15000)
	if os.is_file(tmp) {
		st := os.stat(tmp) or { os.Stat{} }
		if st.size > 0 {
			os.mv(tmp, dst, overwrite: true) or { return false }
			return true
		}
	}
	os.rm(tmp) or {}
	return false
}

fn gen_thumb_chunk(indices []int, items []WallItem, tool string) []bool {
	mut ok := []bool{len: indices.len}
	for i, idx in indices {
		ok[i] = generate_thumb(items[idx].path, items[idx].thumb, tool)
	}
	return ok
}

pub fn cmd_list_wallpapers(args []string) int {
	if args.len < 1 {
		println('[]')
		return 0
	}
	dir := common.expand_home(args[0])
	random_mode := args.len >= 2 && args[1] == 'random'
	exts := ['.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp', '.avif']

	if !os.exists(dir) || !os.is_dir(dir) {
		println(if random_mode { '' } else { '[]' })
		return 0
	}

	mut files := []string{}
	collect_files(dir, mut files)
	mut items := []WallItem{}
	cache_dir := if random_mode { '' } else { wall_thumb_dir() }
	for p in files {
		if !os.is_file(p) {
			continue
		}
		ext := os.file_ext(p).to_lower()
		if ext !in exts {
			continue
		}
		mut item := WallItem{
			path: p
			name: os.base(p)
		}
		st := os.stat(p) or {
			item.thumb = p
			items << item
			continue
		}
		item.mtime = st.mtime
		if !random_mode {
			key := cache_key_hex('${p}|${st.size}|${st.mtime}')
			thumb_p := os.join_path(cache_dir, key + '.jpg')
			item.thumb = thumb_p
			item.needs_gen = !(os.is_file(thumb_p) && (os.stat(thumb_p) or { os.Stat{} }).size > 0)
		}
		items << item
	}

	if items.len == 0 {
		println(if random_mode { '' } else { '[]' })
		return 0
	}
	if random_mode {
		idx := int(rand.u32() % u32(items.len))
		println(items[idx].path)
		return 0
	}

	items.sort_with_compare(fn (a &WallItem, b &WallItem) int {
		if a.mtime != b.mtime {
			return if a.mtime > b.mtime { -1 } else { 1 }
		}
		if a.name < b.name {
			return -1
		}
		if a.name > b.name {
			return 1
		}
		return 0
	})

	mut missing := []int{}
	for i, it in items {
		if it.needs_gen {
			missing << i
		}
	}

	if missing.len > 0 {
		tool := if common.command_exists('magick') {
			'magick'
		} else if common.command_exists('convert') {
			'convert'
		} else if common.command_exists('ffmpeg') {
			'ffmpeg'
		} else {
			''
		}
		if tool == '' {
			for idx in missing {
				items[idx].thumb = items[idx].path
			}
		} else {
			chunk_size := (missing.len + 3) / 4
			mut starts := []int{}
			mut threads := []thread []bool{}
			mut start := 0
			for start < missing.len {
				end := if start + chunk_size > missing.len { missing.len } else { start + chunk_size }
				starts << start
				threads << spawn gen_thumb_chunk(missing[start..end], items.clone(), tool)
				start = end
			}
			for ti, t in threads {
				oks := t.wait()
				for j, ok in oks {
					if !ok {
						idx := missing[starts[ti] + j]
						items[idx].thumb = items[idx].path
					}
				}
			}
		}
	}

	mut sb := strings.new_builder(items.len * 180)
	sb.write_string('[')
	for i, it in items {
		if i > 0 {
			sb.write_string(',')
		}
		sb.write_string('{"path":${common.json_str(it.path)},"name":${common.json_str(it.name)},"thumb":${common.json_str('file://' + it.thumb)}}')
	}
	sb.write_string(']\n')
	print(sb.str())
	return 0
}
