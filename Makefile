PREFIX ?= /usr/local
DESTDIR ?=
VERSION := $(shell sed -n 's/^MOLARCHY_VERSION=//p' cli/lib/core.sh)
GOFLAGS ?=
LDFLAGS := -s -w -X main.version=$(VERSION)

BINDIR := $(DESTDIR)$(PREFIX)/bin
LIBDIR := $(DESTDIR)$(PREFIX)/lib/molarchy
DATADIR := $(DESTDIR)$(PREFIX)/share

.PHONY: all build install install-files uninstall clean

all: build

build:
	CGO_ENABLED=0 go build $(GOFLAGS) -trimpath -ldflags "$(LDFLAGS)" -o cli/bin/ ./cmd/...

install: build install-files

install-files:
	install -Dm755 cli/molarchy "$(BINDIR)/molarchy"
	install -Dm755 cli/lib/molarchy-root "$(LIBDIR)/lib/molarchy-root"
	install -Dm755 cli/lib/run-category "$(LIBDIR)/lib/run-category"
	install -Dm644 cli/lib/*.sh cli/lib/leftovers-keep.txt -t "$(LIBDIR)/lib"
	install -Dm644 cli/commands/*.sh -t "$(LIBDIR)/commands"
	install -Dm644 cli/categories/*.sh -t "$(LIBDIR)/categories"
	install -Dm755 cli/bin/molarchy-analyze cli/bin/molarchy-status -t "$(LIBDIR)/bin"
	install -Dm644 cli/completions/molarchy.bash "$(DATADIR)/bash-completion/completions/molarchy"
	install -Dm644 cli/completions/_molarchy "$(DATADIR)/zsh/site-functions/_molarchy"
	install -Dm644 cli/completions/molarchy.fish "$(DATADIR)/fish/vendor_completions.d/molarchy.fish"
	install -Dm644 LICENSE "$(DATADIR)/licenses/molarchy/LICENSE"

uninstall:
	rm -f "$(BINDIR)/molarchy"
	rm -rf "$(LIBDIR)"
	rm -f "$(DATADIR)/bash-completion/completions/molarchy"
	rm -f "$(DATADIR)/zsh/site-functions/_molarchy"
	rm -f "$(DATADIR)/fish/vendor_completions.d/molarchy.fish"
	rm -rf "$(DATADIR)/licenses/molarchy"

clean:
	rm -rf cli/bin
