#!/usr/bin/env python3
"""Takes the lock screen and home screen layer out of the app. Usage: leave-widgets-out.py <checkout>
The files stay. The app no longer builds or carries the extension, and no longer asks for the group."""
import sys
native = f"{sys.argv[1]}/ios/APEXNative"
def cut(path, pieces):
    text = open(f"{native}/{path}", encoding="utf-8").read()
    for piece, rest in pieces:
        if text.count(piece + rest) != 1: sys.exit(f"{path}: expected once, found {text.count(piece + rest)} times: {piece.strip()[:80]}")
        text = text.replace(piece + rest, rest)
    open(f"{native}/{path}", "w", encoding="utf-8").write(text)
cut("APEXNative.xcodeproj/project.pbxproj", [
    ("\t\t\t\t365757CAE2C3EC078A7F0D56 /* APEXWidgets.appex in Embed Foundation Extensions */,\n", ""),
    ("\t\t\t\tF45D767E30956C2337046A19 /* PBXTargetDependency */,\n", ""),
])
cut("APEX/Info.plist", [("\t<key>NSSupportsLiveActivities</key>\n\t<true/>\n", "")])
cut("APEX/APEX.entitlements", [
    ("\t<key>com.apple.security.application-groups</key>\n\t<array>\n\t\t<string>group.ch.apexperformance.APEX</string>\n\t</array>\n", ""),
])
cut("project.yml", [
    ("      - target: APEXWidgets\n        embed: true\n", ""),
    ("        NSSupportsLiveActivities: true\n", ""),
    ("        com.apple.security.application-groups:\n          - group.ch.apexperformance.APEX\n", "    info:\n      path: APEX/Info.plist\n"),
])
