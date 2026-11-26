// Marvin's contract: the one place the plugin's own state types are written.
// The Questions sidebar adds its keys to `marvin` as it lands.
declare module 'claude-code' {
  interface PluginState {
    marvin: {}
  }
}
