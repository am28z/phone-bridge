# The call-audio helper is started by name with app_process as the shell user.
-keep class io.github.am28z.phonebridge.bridge.audio.AudioHelper { public static void main(java.lang.String[]); }
-keep class io.github.am28z.phonebridge.bridge.audio.ShellAppState { *; }

# The framework calls these by signature: they override methods that are not in the public SDK.
-keepclassmembers class * extends android.bluetooth.BluetoothGattServerCallback {
  public void onConnectionUpdated(android.bluetooth.BluetoothDevice, int, int, int, int);
}
-keepclassmembers class * extends android.bluetooth.BluetoothGattCallback {
  public void onConnectionUpdated(android.bluetooth.BluetoothGatt, int, int, int, int);
}
