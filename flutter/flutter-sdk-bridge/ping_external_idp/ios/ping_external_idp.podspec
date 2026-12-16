#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint ping_external_idp.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'ping_external_idp'
  s.version          = '0.0.1'
  s.summary          = 'Flutter bridge for the Ping External IdP SDK.'
  s.description      = <<-DESC
Flutter bridge for the Ping External IdP SDK: social sign-in (Google, Facebook,
Apple) for Journey callbacks from Dart via ping_core.
                       DESC
  s.homepage         = 'https://github.com/ForgeRock/ping-ios-sdk'
  s.license          = { :file => '../../LICENSE' }
  s.author           = { 'Ping Identity' => 'oss@pingidentity.com' }
  s.source           = { :path => '.' }
  s.source_files = 'ping_external_idp/Sources/ping_external_idp/**/*'
  s.dependency 'Flutter'
  s.dependency 'ping_core'
  s.dependency 'PingExternalIdP', '2.2.0'
  # The native Journey `IdpCallback` finds a provider's handler by class name at runtime, so a
  # provider only works when its pod is linked.
  s.dependency 'PingExternalIdPGoogle', '2.2.0'
  s.dependency 'PingExternalIdPFacebook', '2.2.0'
  s.dependency 'PingExternalIdPApple', '2.2.0'
  s.dependency 'PingJourneyPlugin', '2.2.0'
  s.platform = :ios, '16.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.9'

  s.resource_bundles = {'ping_external_idp_privacy' => ['ping_external_idp/Sources/ping_external_idp/PrivacyInfo.xcprivacy']}
end
