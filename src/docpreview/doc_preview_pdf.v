module docpreview

import common
import dl
import math
import os

// Lazy-loaded Poppler-GLib + Cairo bindings (dlopen only when a PDF is touched).
// Thumbnails and metadata are rendered in-process: no pdftoppm/pdfinfo/pdftotext.
type FnPdfDocNewFromData = fn (data &char, length int, password &char, err &voidptr) voidptr
type FnPdfDocGetNPages = fn (doc voidptr) int
type FnPdfDocGetTitle = fn (doc voidptr) &char
type FnPdfDocGetPage = fn (doc voidptr, index int) voidptr
type FnPdfPageGetSize = fn (page voidptr, width &f64, height &f64) voidptr
type FnPdfPageRender = fn (page voidptr, cr voidptr)
type FnPdfPageGetText = fn (page voidptr) &char
type FnGObjectUnref = fn (obj voidptr)
type FnGFree = fn (mem voidptr)
type FnGErrorFree = fn (err voidptr)
type FnCairoSurfaceCreate = fn (format int, width int, height int) voidptr
type FnCairoCreate = fn (surf voidptr) voidptr
type FnCairoSetSourceRgba = fn (cr voidptr, r f64, g f64, b f64, a f64)
type FnCairoPaint = fn (cr voidptr)
type FnCairoScale = fn (cr voidptr, sx f64, sy f64)
type FnCairoDestroy = fn (cr voidptr)
type FnCairoSurfaceFlush = fn (surf voidptr)
type FnCairoWritePng = fn (surf voidptr, filename &char) int
type FnCairoSurfaceDestroy = fn (surf voidptr)

struct PdfApi {
mut:
	doc_new_from_data  FnPdfDocNewFromData  = unsafe { nil }
	doc_get_n_pages    FnPdfDocGetNPages    = unsafe { nil }
	doc_get_title      FnPdfDocGetTitle     = unsafe { nil }
	doc_get_page       FnPdfDocGetPage      = unsafe { nil }
	page_get_size      FnPdfPageGetSize     = unsafe { nil }
	page_render        FnPdfPageRender      = unsafe { nil }
	page_get_text      FnPdfPageGetText     = unsafe { nil }
	g_object_unref     FnGObjectUnref       = unsafe { nil }
	g_free             FnGFree              = unsafe { nil }
	g_error_free       FnGErrorFree         = unsafe { nil }
	surface_create     FnCairoSurfaceCreate = unsafe { nil }
	cairo_create       FnCairoCreate        = unsafe { nil }
	set_source_rgba    FnCairoSetSourceRgba = unsafe { nil }
	paint              FnCairoPaint         = unsafe { nil }
	scale              FnCairoScale         = unsafe { nil }
	cairo_destroy      FnCairoDestroy       = unsafe { nil }
	surface_flush      FnCairoSurfaceFlush  = unsafe { nil }
	write_png          FnCairoWritePng      = unsafe { nil }
	surface_destroy    FnCairoSurfaceDestroy = unsafe { nil }
}

fn open_shared(preferred string, fallback string) voidptr {
	h := dl.open(preferred, dl.rtld_lazy)
	if h != unsafe { nil } {
		return h
	}
	return dl.open(fallback, dl.rtld_lazy)
}

fn load_pdf_api() (PdfApi, bool) {
	pop := open_shared('libpoppler-glib.so.8', 'libpoppler-glib.so')
	if pop == unsafe { nil } {
		return PdfApi{}, false
	}
	cair := open_shared('libcairo.so.2', 'libcairo.so')
	if cair == unsafe { nil } {
		return PdfApi{}, false
	}
	api := PdfApi{
		doc_new_from_data: FnPdfDocNewFromData(dl.sym(pop, 'poppler_document_new_from_data'))
		doc_get_n_pages:   FnPdfDocGetNPages(dl.sym(pop, 'poppler_document_get_n_pages'))
		doc_get_title:     FnPdfDocGetTitle(dl.sym(pop, 'poppler_document_get_title'))
		doc_get_page:      FnPdfDocGetPage(dl.sym(pop, 'poppler_document_get_page'))
		page_get_size:     FnPdfPageGetSize(dl.sym(pop, 'poppler_page_get_size'))
		page_render:       FnPdfPageRender(dl.sym(pop, 'poppler_page_render'))
		page_get_text:     FnPdfPageGetText(dl.sym(pop, 'poppler_page_get_text'))
		g_object_unref:    FnGObjectUnref(dl.sym(pop, 'g_object_unref'))
		g_free:            FnGFree(dl.sym(pop, 'g_free'))
		g_error_free:      FnGErrorFree(dl.sym(pop, 'g_error_free'))
		surface_create:    FnCairoSurfaceCreate(dl.sym(cair, 'cairo_image_surface_create'))
		cairo_create:      FnCairoCreate(dl.sym(cair, 'cairo_create'))
		set_source_rgba:   FnCairoSetSourceRgba(dl.sym(cair, 'cairo_set_source_rgba'))
		paint:             FnCairoPaint(dl.sym(cair, 'cairo_paint'))
		scale:             FnCairoScale(dl.sym(cair, 'cairo_scale'))
		cairo_destroy:     FnCairoDestroy(dl.sym(cair, 'cairo_destroy'))
		surface_flush:     FnCairoSurfaceFlush(dl.sym(cair, 'cairo_surface_flush'))
		write_png:         FnCairoWritePng(dl.sym(cair, 'cairo_surface_write_to_png'))
		surface_destroy:   FnCairoSurfaceDestroy(dl.sym(cair, 'cairo_surface_destroy'))
	}
	if voidptr(api.doc_new_from_data) == unsafe { nil }
		|| voidptr(api.page_render) == unsafe { nil }
		|| voidptr(api.write_png) == unsafe { nil } {
		return PdfApi{}, false
	}
	return api, true
}

fn open_pdf_doc(path string) (PdfApi, []u8, voidptr) {
	api, ok := load_pdf_api()
	if !ok {
		return PdfApi{}, []u8{}, unsafe { nil }
	}
	raw := os.read_bytes(path) or { return PdfApi{}, []u8{}, unsafe { nil } }
	if raw.len == 0 {
		return PdfApi{}, []u8{}, unsafe { nil }
	}
	mut gerr := voidptr(unsafe { nil })
	doc := api.doc_new_from_data(unsafe { &char(raw.data) }, raw.len, unsafe { nil }, &gerr)
	if gerr != unsafe { nil } {
		api.g_error_free(gerr)
	}
	if doc == unsafe { nil } {
		return PdfApi{}, []u8{}, unsafe { nil }
	}
	return api, raw, doc
}

struct PdfPreviewResult {
mut:
	thumb_path string
	pages      int
	title      string
	excerpt    string
}

// Single-pass PDF preview: opens the PDF once for thumbnail, page count, title, and text.
// Falls back to `rawstroke` if Poppler-GLib is unavailable.
fn inspect_pdf_preview(path string, size i64, mtime i64, page int, scale int, want_thumb bool, want_text bool, max_chars int, persist bool) PdfPreviewResult {
	mut res := PdfPreviewResult{}
	cache_dir := thumb_cache_dir_for(persist)
	key := doc_cache_key(path, size, mtime, page, scale)
	out_png := os.join_path(cache_dir, 'pdf-${key}.png')
	have_cached_thumb := want_thumb && os.is_file(out_png) && os.file_size(out_png) > 0
	if have_cached_thumb {
		res.thumb_path = out_png
	}
	api, _raw, doc := open_pdf_doc(path)
	if doc == unsafe { nil } {
		if want_thumb && !have_cached_thumb {
			res.thumb_path = render_note_thumb(path, '.pdf', size, mtime, page, scale, persist)
		}
		nm := note_meta_and_text(path, page, want_text, max_chars)
		res.pages = nm.pages
		res.title = nm.title
		res.excerpt = nm.excerpt
		return res
	}
	defer { api.g_object_unref(doc) }
	res.pages = api.doc_get_n_pages(doc)
	tp := api.doc_get_title(doc)
	if tp != unsafe { nil } {
		res.title = unsafe { cstring_to_vstring(tp) }.trim_space()
		api.g_free(tp)
	}
	if res.pages <= 0 {
		return res
	}
	idx := common.imax(1, common.imin(page, res.pages)) - 1
	pg := api.doc_get_page(doc, idx)
	if pg == unsafe { nil } {
		return res
	}
	defer { api.g_object_unref(pg) }

	if want_thumb && !have_cached_thumb {
		mut w_pt := 0.0
		mut h_pt := 0.0
		api.page_get_size(pg, &w_pt, &h_pt)
		if w_pt <= 0.0 {
			w_pt = 595.0
		}
		if h_pt <= 0.0 {
			h_pt = 842.0
		}
		target := f64(common.imax(32, scale))
		ratio := target / (if w_pt > h_pt { w_pt } else { h_pt })
		px_w := common.imax(1, int(math.round(w_pt * ratio)))
		px_h := common.imax(1, int(math.round(h_pt * ratio)))
		surf := api.surface_create(1, px_w, px_h)
		if surf != unsafe { nil } {
			defer { api.surface_destroy(surf) }
			cr := api.cairo_create(surf)
			if cr != unsafe { nil } {
				api.set_source_rgba(cr, 1.0, 1.0, 1.0, 1.0)
				api.paint(cr)
				api.scale(cr, f64(px_w) / w_pt, f64(px_h) / h_pt)
				api.page_render(pg, cr)
				api.cairo_destroy(cr)
				api.surface_flush(surf)
				tmp_png := os.join_path(cache_dir, 'pdf-${key}.${os.getpid()}.tmp.png')
				os.rm(tmp_png) or {}
				status := api.write_png(surf, &char(tmp_png.str))
				if status == 0 && os.is_file(tmp_png) && os.file_size(tmp_png) > 0 {
					os.mv(tmp_png, out_png) or {}
					if os.is_file(out_png) && os.file_size(out_png) > 0 {
						res.thumb_path = out_png
					}
				}
				os.rm(tmp_png) or {}
			}
		}
	}

	if want_text {
		txtp := api.page_get_text(pg)
		if txtp != unsafe { nil } {
			txt := unsafe { cstring_to_vstring(txtp) }.trim_space()
			api.g_free(txtp)
			res.excerpt = if txt.len > max_chars { txt[..max_chars] } else { txt }
		}
	}
	return res
}

fn render_pdf_thumb(path string, size i64, mtime i64, page int, scale int, persist bool) string {
	return inspect_pdf_preview(path, size, mtime, page, scale, true, false, 0, persist).thumb_path
}
