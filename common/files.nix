_: {
  home.file = {
    ".hushlogin".text = "";

    # Supply-chain protection: refuse npm/Bun/PyPI/RubyGems packages
    # younger than 7 days, so freshly-published malicious versions get
    # caught before we install. pip key requires pip 26.1+; uv duration
    # syntax requires uv 0.9.17+; Bundler cooldown requires Bundler 4.0.13+.
    # Checked by Pareto Security's "Package Manager Release Age" check.
    ".npmrc".text = ''
      min-release-age=7
      minimum-release-age=10080
      save-exact=true
    '';
    ".bunfig.toml".text = ''
      [install]
      minimumReleaseAge = 604800
    '';
    ".config/uv/uv.toml".text = ''
      exclude-newer = "7 days"
    '';
    ".config/pip/pip.conf".text = ''
      [global]
      uploaded-prior-to = P7D
    '';
    ".bundle/config".text = ''
      ---
      BUNDLE_COOLDOWN: "7"
    '';
  };
}
