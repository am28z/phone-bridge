# Local pod for the Phone Bridge wire protocol. Reference it from the app's
# Podfile with a :path pointing at this directory.
Pod::Spec.new do |s|
  s.name                  = 'BridgeProtocol'
  s.version               = '0.1.0'
  s.summary               = 'Phone Bridge wire protocol: framing, pairing URI, handshake, envelopes, and messages.'
  s.description           = 'Swift implementation of packages/protocol/PROTOCOL.md. Uses CryptoKit only.'
  s.homepage              = 'https://github.com/am28z'
  s.license               = { :type => 'MIT', :text => 'Personal project.' }
  s.author                = 'am28z'
  s.source                = { :git => '' }

  s.ios.deployment_target = '26.0'
  s.swift_version         = '5.9'

  s.source_files          = 'Sources/BridgeProtocol/**/*.swift'
  s.frameworks            = 'CryptoKit'
end
