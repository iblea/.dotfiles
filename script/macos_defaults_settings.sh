#!/bin/bash

# 이전 입력 소스 선택 -> cmd+space
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 60 \
"<dict>
  <key>enabled</key><true/>
  <key>value</key>
  <dict>
    <key>parameters</key>
    <array>
      <integer>32</integer>
      <integer>49</integer>
      <integer>1048576</integer>
    </array>
    <key>type</key><string>standard</string>
  </dict>
</dict>"


# 입력 메뉴에서 다음 소스 선택 -> f19
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 61 \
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


# 도움말 메뉴 보기 (Option+Cmd+/, 비활성)
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 98 \
"<dict>
  <key>enabled</key><false/>
  <key>value</key>
  <dict>
    <key>parameters</key>
    <array>
      <integer>47</integer>
      <integer>44</integer>
      <integer>1572864</integer>
    </array>
    <key>type</key><string>standard</string>
  </dict>
</dict>"

/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u


# 서비스 단축키

## all (NSGlobalDomain)
# 로그아웃 메뉴명에 사용자 전체 이름 포함 (GNU id 회피용 절대경로)
user_name="$(/usr/bin/id -F)"
defaults write -g NSUserKeyEquivalents -dict-add \
    "${user_name} 로그아웃" "@~'" \
    "${user_name} 로그아웃..." "@~'" \
    "잠금 화면" "@~;" \
    "전체 화면 시작" "@~f" \
    "전체 화면 종료" "@~f" \
    "최소화" "@~g"

## finder
defaults write com.apple.finder NSUserKeyEquivalents -dict-add "New Ghostty Window Here" "@e"
killall Finder

## Browser (@=Cmd, ^=Ctrl, ~=Option, $=Shift)
defaults write com.google.Chrome NSUserKeyEquivalents -dict-add \
    "개발자 도구" "@^e" \
    "한국어(으)로 번역" "@~d"
defaults write com.citrolabs.ego.lite NSUserKeyEquivalents -dict-add \
    "개발자 도구" "@^e"

## sticker
# 메모 / 텍스트 편집기 / 스티커 공통
for app in com.apple.Notes com.apple.TextEdit com.apple.Stickies; do
    defaults write "$app" NSUserKeyEquivalents -dict-add \
        "붙여넣고 스타일 일치" "@v" \
        "붙여넣기" "@~v"
done


## discord
# user_name: ## all 에서 정의
defaults write com.hnc.Discord NSUserKeyEquivalents -dict-add \
    "${user_name} 로그아웃" "@~'" \
    "${user_name} 로그아웃..." "@~'" \
    "잠금 화면" "@~;" \
    "전체 화면 시작" "@~f" \
    "전체 화면 종료" "@~f" \
    "최소화" "@~g"

## preview.app
defaults write com.apple.Preview NSUserKeyEquivalents -dict-add \
    "텍스트 밑줄체" "@^e" \
    "텍스트 하이라이트" "@^d" \
    "텍스트" "@^a" \
    "페이지로 이동..." "@g" \
    "화살표" "@^t"

## burp suite
# install4j 생성 번들 ID라 Info.plist에서 조회 (미설치 시 건너뜀)
burp_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \
    "/Applications/Burp Suite Community Edition.app/Contents/Info.plist" 2>/dev/null)"
if [ -n "$burp_id" ]; then
    defaults write "$burp_id" NSUserKeyEquivalents -dict-add \
        "개발자 도구" "@^e"
fi


# 시스템 설정 > 키보드 단축키 > 앱 단축키 목록에 표시 (중복 등록 방지)
for app in com.google.Chrome com.citrolabs.ego.lite \
           com.apple.Notes com.apple.TextEdit com.apple.Stickies \
           com.hnc.Discord com.apple.Preview ${burp_id:+"$burp_id"}; do
    defaults read com.apple.universalaccess com.apple.custommenu.apps 2>/dev/null | grep -q "\"$app\"" ||
        defaults write com.apple.universalaccess com.apple.custommenu.apps -array-add "$app"
done



