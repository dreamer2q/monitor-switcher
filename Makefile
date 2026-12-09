PREFIX ?= /opt/homebrew
BINDIR ?= $(PREFIX)/bin
APPDIR ?= /Applications
APP_NAME := MonitorSwitcher.app
CLI_NAME := monitor-switcher

.PHONY: all build install install-cli install-app uninstall test doctor detect clean

all: build

build:
	@./scripts/build-app.sh build

install: install-cli install-app
	@echo "Installed CLI to $(BINDIR)/$(CLI_NAME) and app to $(APPDIR)/$(APP_NAME)"
	@echo "Run '$(CLI_NAME) init' then '$(CLI_NAME) detect' to configure your monitors."

install-cli:
	@mkdir -p "$(BINDIR)"
	@install -m 755 bin/$(CLI_NAME) "$(BINDIR)/$(CLI_NAME)"
	@echo "Installed $(BINDIR)/$(CLI_NAME)"

install-app: build
	@rm -rf "$(APPDIR)/$(APP_NAME)"
	@cp -R "build/$(APP_NAME)" "$(APPDIR)/$(APP_NAME)"
	@echo "Installed $(APPDIR)/$(APP_NAME)"

uninstall:
	@rm -f "$(BINDIR)/$(CLI_NAME)"
	@rm -rf "$(APPDIR)/$(APP_NAME)"
	@rm -f "$(HOME)/Library/LaunchAgents/com.monitorswitcher.app.plist"
	@echo "Uninstalled $(CLI_NAME), $(APP_NAME), and LaunchAgent (user config kept at ~/.config/monitor-switcher/config)"

test:
	@./tests/test_cli.sh
	@./tests/test_app_build.sh

doctor:
	@./bin/$(CLI_NAME) doctor

detect:
	@./bin/$(CLI_NAME) detect

clean:
	@rm -rf build dist
