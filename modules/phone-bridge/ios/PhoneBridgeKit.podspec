Pod::Spec.new do |s|
  s.name           = 'PhoneBridgeKit'
  s.version        = '0.1.0'
  s.summary        = 'Phone Bridge iOS client: BLE link, CallKit, Contacts, notifications'
  s.description    = s.summary
  s.license        = 'UNLICENSED'
  s.author         = 'Phone Bridge'
  s.homepage       = 'https://github.com/am28z/phone-bridge'
  s.platforms      = { :ios => '26.0' }
  s.swift_version  = '5.9'
  s.source         = { git: '' }
  s.static_framework = true

  s.dependency 'ExpoModulesCore'
  s.dependency 'BridgeProtocol'

  s.source_files = '**/*.swift'
  s.frameworks = 'CoreBluetooth', 'CallKit', 'Contacts', 'UserNotifications', 'Intents', 'Network'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'SWIFT_COMPILATION_MODE' => 'wholemodule'
  }
end
