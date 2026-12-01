# A single package exception is supported. Tor Browser runs its own Tor client.
def invalid_lockdown_exception:
  has("vpn_lockdown_allow") and
  (.vpn != "orbot" or .vpn_pkg != "org.torproject.android" or .vpn_lockdown != true or
   .vpn_lockdown_allow != "org.torproject.torbrowser");
