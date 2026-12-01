#!/bin/bash

defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 60 \
"<dict>
  <key>enabled</key><true/>
  <key>value</key>
  <dict>
    <key>parameters</key>
    <array>
      <integer>65535</integer>
      <integer>80</integer>
      <integer>8388608</integer>
    </array>
    <key>type</key><string>standard</string>
  </dict>
</dict>"

/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u


# 서비스 단축키
defaults write com.apple.finder NSUserKeyEquivalents -dict "New Ghostty Window Here" "@e"
killall Finder

