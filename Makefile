V ?= v
PREFIX ?= $(HOME)/.local
BIN := dctl
SRCS := $(shell find src -name '*.v')

.PHONY: all build install test check fmt clean

all: build

build: $(BIN)

$(BIN): $(SRCS)
	$(V) -enable-globals -prod -o $(BIN) src

install: build
	install -Dm755 $(BIN) "$(PREFIX)/bin/$(BIN)"
	ln -sf "$(PREFIX)/bin/$(BIN)" "$(PREFIX)/bin/dtheme-host"

test:
	$(V) -enable-globals test src

check:
	$(V) -enable-globals -check src
	@python3 -c 'import glob; bad=[(p, sum(1 for _ in open(p))) for p in sorted(glob.glob("src/**/*.v", recursive=True))]; over=[x for x in bad if x[1] > 251]; assert not over, f"Files exceeding 251 lines: {over}"; print(f"Line-limit check OK ({len(bad)} files, max {max(n for _, n in bad)} lines).")'

fmt:
	$(V) fmt -w src

clean:
	rm -f $(BIN)
