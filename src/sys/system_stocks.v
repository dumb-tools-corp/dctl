module sys

import common

import json2
import math
import strings

struct ChartMeta {
	symbol              string
	short_name          string @[json: 'shortName']
	long_name           string @[json: 'longName']
	currency            string
	regular_market_price f64   @[json: 'regularMarketPrice']
	chart_previous_close f64   @[json: 'chartPreviousClose']
	previous_close       f64   @[json: 'previousClose']
}

struct ChartQuote {
	close []?f64
}

struct ChartIndicators {
	quote []ChartQuote
}

struct ChartResult {
	meta       ChartMeta
	indicators ChartIndicators
}

struct ChartBody {
	result []ChartResult
}

struct ChartRoot {
	chart ChartBody
}

struct StockRow {
mut:
	ok       bool
	symbol   string
	name     string
	currency string
	price    f64
	change   f64
	pct      f64
	spark    []f64
}

fn round2(v f64) f64 {
	return math.round(v * 100.0) / 100.0
}

fn fetch_one_stock(sym string) StockRow {
	mut payload := ''
	for host in ['query1.finance.yahoo.com', 'query2.finance.yahoo.com'] {
		url := 'https://${host}/v8/finance/chart/${common.url_encode(sym)}?range=5d&interval=1d'
		r := common.capture_timeout(['curl', '-fsSL', '--max-time', '6', '-A', 'Mozilla/5.0', url], 7000)
		if r.exit_code == 0 && r.output != '' {
			payload = r.output
			break
		}
	}
	if payload == '' {
		return StockRow{}
	}
	root := json2.decode[ChartRoot](payload) or { return StockRow{} }
	if root.chart.result.len == 0 {
		return StockRow{}
	}
	res := root.chart.result[0]
	price := res.meta.regular_market_price
	if price == 0.0 {
		return StockRow{}
	}
	mut prev := price
	if res.meta.chart_previous_close != 0.0 {
		prev = res.meta.chart_previous_close
	} else if res.meta.previous_close != 0.0 {
		prev = res.meta.previous_close
	}

	mut row := StockRow{
		ok:       true
		symbol:   if res.meta.symbol != '' { res.meta.symbol } else { sym }
		name:     if res.meta.short_name != '' { res.meta.short_name } else if res.meta.long_name != '' {
			res.meta.long_name
		} else {
			sym
		}
		currency: if res.meta.currency != '' { res.meta.currency } else { 'USD' }
		price:    round2(price)
		change:   round2(price - prev)
		pct:      round2(if prev > 0.0 { (price - prev) / prev * 100.0 } else { 0.0 })
	}
	if res.indicators.quote.len > 0 {
		for c in res.indicators.quote[0].close {
			if v := c {
				row.spark << round2(v)
			}
		}
	}
	if row.spark.len == 0 || row.spark[row.spark.len - 1] != row.price {
		row.spark << row.price
	}
	if row.spark.len > 8 {
		row.spark = row.spark[row.spark.len - 8..]
	}
	return row
}

pub fn cmd_fetch_stocks(args []string) int {
	mut symbols := []string{}
	for a in args {
		for part in a.split(',') {
			s := part.trim_space().to_upper()
			if s != '' && s !in symbols {
				symbols << s
			}
		}
	}
	if symbols.len > 8 {
		symbols = symbols[..8]
	}
	if symbols.len == 0 {
		println('{"ok":false,"rows":[]}')
		return 0
	}

	mut threads := []thread StockRow{cap: symbols.len}
	for sym in symbols {
		threads << spawn fetch_one_stock(sym)
	}
	mut results := []StockRow{cap: threads.len}
	for t in threads {
		results << t.wait()
	}

	mut rows := []StockRow{}
	for r in results {
		if r.ok {
			rows << r
		}
	}

	mut sb := strings.new_builder(256)
	sb.write_string('{"ok":${rows.len > 0},"rows":[')
	for i, r in rows {
		if i > 0 {
			sb.write_string(',')
		}
		sb.write_string('{"symbol":${common.json_str(r.symbol)},"name":${common.json_str(r.name)},"currency":${common.json_str(r.currency)},')
		sb.write_string('"price":${r.price:.2f},"change":${r.change:.2f},"pct":${r.pct:.2f},"spark":[')
		for j, v in r.spark {
			if j > 0 {
				sb.write_string(',')
			}
			sb.write_string('${v:.2f}')
		}
		sb.write_string(']}')
	}
	sb.write_string(']}\n')
	print(sb.str())
	return 0
}
