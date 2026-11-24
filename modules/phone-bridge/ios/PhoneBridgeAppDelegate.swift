import ExpoModulesCore
import Intents
import UIKit

/// Boots the client at launch, including background relaunches by Core Bluetooth state
/// restoration, and handles "call back" from the Phone app's Recents (INStartCallIntent).
public class PhoneBridgeAppDelegate: ExpoAppDelegateSubscriber {
  public func application(_ application: UIApplication,
                          didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    BridgeClient.shared.boot()
    return true
  }

  public func application(_ application: UIApplication, continue userActivity: NSUserActivity,
                          restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
    guard let intent = userActivity.interaction?.intent as? INStartCallIntent,
          let handle = intent.contacts?.first?.personHandle?.value else { return false }
    BridgeClient.shared.dial(handle)
    return true
  }
}
