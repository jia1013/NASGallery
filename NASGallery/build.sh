set -euo pipefail
swift test
xcodegen generate
xcodebuild -project LumiDuo.xcodeproj -scheme LumiDuo -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
mkdir -p artifacts/Payload
ditto build/Build/Products/Release-iphoneos/LumiDuo.app artifacts/Payload/LumiDuo.app
cd artifacts
test -x Payload/LumiDuo.app/LumiDuo
/usr/bin/ditto -c -k --keepParent Payload nas图库.ipa
unzip -t nas图库.ipa
