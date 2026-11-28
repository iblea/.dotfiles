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

