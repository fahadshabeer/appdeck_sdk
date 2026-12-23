#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint appdeck_sdk.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'appdeck_sdk'
  s.version          = '1.0.0'
  s.summary          = 'AppDeck for Flutter: safe request tokens, remote config, analytics and feedback.'
  s.description      = <<-DESC
AppDeck for Flutter: safe request tokens, remote config, analytics and feedback.
                       DESC
  s.homepage         = 'https://portal.invosplit.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Invosplit' => 'support@invosplit.com' }
  s.source           = { :path => '.' }
  s.source_files = 'appdeck_sdk/Sources/appdeck_sdk/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  s.resource_bundles = {'appdeck_sdk_privacy' => ['appdeck_sdk/Sources/appdeck_sdk/PrivacyInfo.xcprivacy']}
end
