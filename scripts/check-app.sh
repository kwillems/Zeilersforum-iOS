#!/bin/sh
# Controleert de schermen van de app zonder Xcode: bouwt een kopie tijdelijk als Mac-programma
# met `swift build`. iOS-specifieke delen staan in Platform.swift en BBTextEditor.swift achter
# `#if os(iOS)`. De Command Line Tools missen de SwiftUI-macro voor @State; in de kopie wordt
# @State daarom vervangen door een eenvoudige vervanger (ZState). Met Xcode is dit niet nodig.
set -e
cd "$(dirname "$0")/../ZeilersforumKit"
DIR=Sources/AppCheck
rm -rf "$DIR"; mkdir -p "$DIR"
trap 'rm -rf "$DIR"' EXIT
for f in ../Zeilersforum/Sources/*.swift; do
  sed -e 's/@State /@ZState /g' "$f" > "$DIR/$(basename "$f")"
done
cat > "$DIR/_ZState.swift" <<'SWIFT'
import SwiftUI
@propertyWrapper struct ZState<Value>: DynamicProperty {
    private final class Box { var v: Value; init(_ v: Value) { self.v = v } }
    private let box: Box
    init(wrappedValue: Value) { box = Box(wrappedValue) }
    init(initialValue: Value) { box = Box(initialValue) }
    var wrappedValue: Value { get { box.v } nonmutating set { box.v = newValue } }
    var projectedValue: Binding<Value> { Binding(get: { box.v }, set: { box.v = $0 }) }
}
SWIFT
ZF_APPCHECK=1 swift build --target AppCheck 2>&1 | sed 's/\x1b\[[0-9;]*m//g' \
  | grep -oE "AppCheck/[A-Za-z_]+\.swift:[0-9]+:[0-9]+: (error|warning): [^|]*" | sort -u || true
ZF_APPCHECK=1 swift build --target AppCheck 2>&1 | tail -1
echo "klaar"
