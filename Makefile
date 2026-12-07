# Makefile for xhisper

UNAME_S := $(shell uname -s)

CC ?= cc
CFLAGS = -O2 -Wall -Wextra
PREFIX = /usr/local
BINDIR = $(PREFIX)/bin

# Local transcription (whisper.cpp)
MODEL ?= large-v3-turbo-q5_0
MODEL_DIR ?= $(or $(XDG_DATA_HOME),$(HOME)/.local/share)/xhisper/models
MODEL_URL = https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-$(MODEL).bin

ifeq ($(UNAME_S),Darwin)
LDLIBS = -framework ApplicationServices -framework CoreFoundation
ALL = xhispertool
else
LDLIBS =
ALL = xhispertool test
endif

all: $(ALL)

xhispertool: xhispertool.c xhispertool_macos.c
	$(CC) $(CFLAGS) xhispertool.c -o xhispertool $(LDLIBS)
	ln -sf xhispertool xhispertoold

test: test.c
	$(CC) $(CFLAGS) test.c -o test

install: xhispertool xhisper.sh
	install -d $(DESTDIR)$(BINDIR)
	install -m 755 xhispertool $(DESTDIR)$(BINDIR)/xhispertool
	ln -sf xhispertool $(DESTDIR)$(BINDIR)/xhispertoold
	install -m 755 xhisper.sh $(DESTDIR)$(BINDIR)/xhisper

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/xhisper
	rm -f $(DESTDIR)$(BINDIR)/xhispertool
	rm -f $(DESTDIR)$(BINDIR)/xhispertoold

model:
	mkdir -p "$(MODEL_DIR)"
	curl -L --fail -o "$(MODEL_DIR)/ggml-$(MODEL).bin" "$(MODEL_URL)"

clean:
	rm -f xhispertool xhispertoold test

.PHONY: all install uninstall clean model
