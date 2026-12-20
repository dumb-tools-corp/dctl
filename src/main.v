module main

import core
import daemon
import docpreview
import media
import os
import portal
import sys
import widget

fn main() {
	args := os.args
	if args.len >= 1 && os.base(args[0]) == 'dtheme-host' {
		exit(daemon.cmd_dtheme_host(args[1..]))
	}
	if args.len < 2 {
		eprintln('usage: dctl <subcommand> [args...]')
		exit(2)
	}
	exit(dispatch(args[1], args[2..]))
}

fn dispatch(sub string, args []string) int {
	return match sub {
		// Core system & persistence
		'atomic-write' { core.cmd_atomic_write(args) }
		'clipboard-folders' { core.cmd_clipboard_folders(args) }
		'battery-limit' { core.cmd_battery_limit(args) }
		'graceful-sleep' { core.cmd_graceful_sleep(args) }
		'nightlight' { core.cmd_nightlight(args) }
		'annotate-ops' { core.cmd_annotate_ops(args) }
		'tail-jsonl' { core.cmd_tail_jsonl(args) }
		'folder-peek' { core.cmd_folder_peek(args) }
		// System, network & hardware
		'dsearch-settings' { sys.cmd_dsearch_settings(args) }
		'fetch-stocks' { sys.cmd_fetch_stocks(args) }
		'battery-history' { sys.cmd_battery_history(args) }
		'wifi-qr' { sys.cmd_wifi_qr(args) }
		'hotspot-ctl' { sys.cmd_hotspot_ctl(args) }
		// Media, capture & document preview
		'list-wallpapers' { media.cmd_list_wallpapers(args) }
		'wallpaper-contrast' { media.cmd_wallpaper_contrast(args) }
		'annotate-image' { media.cmd_annotate_image(args) }
		'scroll-capture' { media.cmd_scroll_capture(args) }
		'capture-prep' { media.cmd_capture_prep(args) }
		'sample-color' { media.cmd_sample_color(args) }
		'doc-preview' { docpreview.cmd_doc_preview(args) }
		'thumbnail' { docpreview.cmd_doc_thumbnail(args) }
		// Desktop portal
		'pick-folder' { portal.cmd_pick_folder(args) }
		'pick-image' { portal.cmd_pick_image(args) }
		'set-avatar' { portal.cmd_set_avatar(args) }
		'show-in-folder' { portal.cmd_show_in_folder(args) }
		// Service & background daemons
		'service' { daemon.cmd_service(args) }
		'serve' { daemon.cmd_service(['run']) }
		'bluez-agent' { daemon.cmd_bluez_agent(args) }
		'screensaver-bridge' { daemon.cmd_screensaver_bridge(args) }
		'automount' { daemon.cmd_automount(args) }
		'dtheme-host' { daemon.cmd_dtheme_host(args) }
		'nm-monitor' { daemon.cmd_nm_monitor(args) }
		'nm-connect' { daemon.cmd_nm_connect(args) }
		// Widget platform registry & SQLite persistence
		'widget' { widget.cmd_widget(args) }
		else {
			eprintln("dctl: unknown subcommand '${sub}'")
			2
		}
	}
}
