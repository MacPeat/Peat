/// Keep the GUI, CLI and URL handlers on the same edition. SwiftPM supplies
/// DEBUG to package targets for the Debug build configuration.
public enum PeatIdentity {
    #if DEBUG
    public static let name = "Peat Dev"
    public static let bundleID = "de.himbeles.Peat.dev"
    public static let scheme = "peat-dev"
    #else
    public static let name = "Peat"
    public static let bundleID = "de.himbeles.Peat"
    public static let scheme = "peat"
    #endif

    public static let loaderID = bundleID + ".WineLoader"
}
