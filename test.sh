set -eu
cd "$(dirname "$0")"
mkdir -p work/test
sed -e '/^app.run()/d' -e 's@var session:URL .*@var session:URL {URL(fileURLWithPath:"work/test/session.json")}@' -e 's/let prefs=UserDefaults.standard/let prefs=UserDefaults(suiteName:"com.billsworkbench.tests")!/' main.swift > work/test/main.swift
cat Smoke.txt >> work/test/main.swift
swiftc -module-cache-path work/cache -swift-version 6 -O Workspace.swift Search.swift Extras.swift Gutter.swift Editor.swift Sidebar.swift Tools.swift Decoration.swift work/test/main.swift -o work/test/check
work/test/check --test
