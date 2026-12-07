# The app reaches these classes only by Class.forName / getMethod.
# R8 otherwise renames them and the release build reports local Hermes
# and Phone use as unsupported.
-keep class com.hermesagent.ares.localruntime.LocalRuntimeBridge { *; }
-keep class com.hermesagent.ares.phoneuse.PhoneUseHostApi { *; }
