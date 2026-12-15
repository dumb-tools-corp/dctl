module sys

import common

import json2
import strings
import toml

struct DSearchImages {
	ocr      bool = true
	captions bool
}

struct DSearchPdf {
	enabled bool = true
}

struct DSearchIndexing {
	embeddings_enabled bool
	images             DSearchImages
	pdf                DSearchPdf
}

struct DSearchSearch {
	include_hidden      bool
	default_limit       int = 20
	scan_max_depth      int = 6
	excluded_extensions []string
}

struct DSearchResources {
	pause_on_battery bool = true
}

struct DSearchSettings {
	search    DSearchSearch
	indexing  DSearchIndexing
	resources DSearchResources
}

struct DSearchShow {
	settings DSearchSettings
}

fn dsearch_effective_json() string {
	if !common.command_exists('dsearch') {
		return '{"error":"dsearch binary not found"}\n'
	}
	r := common.capture_timeout(['dsearch', 'config', 'show'], 10000)
	if r.timed_out {
		return '{"error":"dsearch config show timed out"}\n'
	}
	if r.exit_code != 0 || r.output.trim_space() == '' {
		return '{"error":"dsearch config show failed"}\n'
	}
	mut include_hidden := false
	mut default_limit := 20
	mut scan_max_depth := 6
	mut excluded_extensions := []string{}
	mut embeddings_enabled := false
	mut images_ocr := true
	mut images_captions := false
	mut pdf_enabled := true
	mut pause_on_battery := true

	if show := json2.decode[DSearchShow](r.output) {
		include_hidden = show.settings.search.include_hidden
		default_limit = show.settings.search.default_limit
		scan_max_depth = show.settings.search.scan_max_depth
		excluded_extensions = show.settings.search.excluded_extensions
		embeddings_enabled = show.settings.indexing.embeddings_enabled
		images_ocr = show.settings.indexing.images.ocr
		images_captions = show.settings.indexing.images.captions
		pdf_enabled = show.settings.indexing.pdf.enabled
		pause_on_battery = show.settings.resources.pause_on_battery
	} else {
		doc := toml.parse_text(r.output) or {
			return '{"error":"dsearch config show returned invalid TOML/JSON"}\n'
		}
		include_hidden = doc.value('search.include_hidden').default_to(false).bool()
		default_limit = doc.value('search.default_limit').default_to(20).int()
		scan_max_depth = doc.value('search.scan_max_depth').default_to(6).int()
		embeddings_enabled = doc.value('indexing.embeddings_enabled').default_to(false).bool()
		images_ocr = doc.value('indexing.images.ocr').default_to(true).bool()
		images_captions = doc.value('indexing.images.captions').default_to(false).bool()
		pdf_enabled = doc.value('indexing.pdf.enabled').default_to(true).bool()
		pause_on_battery = doc.value('resources.pause_on_battery').default_to(true).bool()
		for item in doc.value('search.excluded_extensions').array() {
			excluded_extensions << item.string()
		}
	}
	mut excl := '['
	for i, e in excluded_extensions {
		if i > 0 {
			excl += ','
		}
		excl += common.json_str(e)
	}
	excl += ']'

	mut sb := strings.new_builder(256)
	sb.write_string('{')
	sb.write_string('"include_hidden":${include_hidden},')
	sb.write_string('"default_limit":${default_limit},')
	sb.write_string('"scan_max_depth":${scan_max_depth},')
	sb.write_string('"excluded_extensions":${excl},')
	sb.write_string('"embeddings_enabled":${embeddings_enabled},')
	sb.write_string('"images_ocr":${images_ocr},')
	sb.write_string('"images_captions":${images_captions},')
	sb.write_string('"pdf_enabled":${pdf_enabled},')
	sb.write_string('"pause_on_battery":${pause_on_battery}')
	sb.write_string('}\n')
	return sb.str()
}

fn is_integer(s string) bool {
	if s.len == 0 {
		return false
	}
	mut i := if s[0] == `-` { 1 } else { 0 }
	if i >= s.len {
		return false
	}
	for ; i < s.len; i++ {
		if s[i] < `0` || s[i] > `9` {
			return false
		}
	}
	return true
}

