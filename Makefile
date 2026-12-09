PREFIX ?= /opt/homebrew
BINDIR ?= $(PREFIX)/bin
APPDIR ?= /Applications
APP_NAME := MonitorSwitcher.app
CLI_NAME := monitor-switcher
APP_BIN := $(APPDIR)/$(APP_NAME)/Contents/MacOS/MonitorSwitcher

.PHONY: all build install install-app install-cli-link uninstall test doctor detect clean

all: build

build:
	@./scripts/build-app.sh build release

install: install-app install-cli-link
	@echo "Installed $(APPDIR)/$(APP_NAME) and CLI symlink $(BINDIR)/$(CLI_NAME)"
	@echo "Run '$(CLI_NAME) init' then '$(CLI_NAME) detect' to configure your monitors."

install-app: build
	@rm -rf "$(APPDIR)/$(APP_NAME)"
	@cp -R "build/$(APP_NAME)" "$(APPDIR)/$(APP_NAME)"
	@echo "Installed $(APPDIR)/$(APP_NAME)"

install-cli-link:
	@mkdir -p "$(BINDIR)"
	@ln -sf "$(APP_BIN)" "$(BINDIR)/$(CLI_NAME)"
	@echo "Linked $(BINDIR)/$(CLI_NAME) -> $(APP_BIN)"

uninstall:
	@rm -f "$(BINDIR)/$(CLI_NAME)"
	@rm -rf "$(APPDIR)/$(APP_NAME)"
	@rm -f "$(HOME)/Library/LaunchAgents/com.monitorswitcher.app.plist"
	@echo "Uninstalled $(APP_NAME), $(CLI_NAME) symlink, and LaunchAgent (user config kept at ~/.config/monitor-switcher/config)"

test:
	@swift test
	@./scripts/verify-bundle.sh

doctor:
	@swift run MonitorSwitcher doctor

detect:
	@swift run MonitorSwitcher detect

clean:
	@swift package clean
	@rm -rf build dist .build
