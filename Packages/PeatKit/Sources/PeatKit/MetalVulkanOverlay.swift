import Foundation

/// MetalVulkan's standalone release includes the Wine module and the driver.
/// Assemble the DXVK and VKD3D-Proton files in Peat's overlay search path so
/// changing modes never replaces files in system32 or the Wine distribution.
enum MetalVulkanOverlay {
    static func assemble(in staging: URL) throws {
        let fm = FileManager.default
        let sources = staging.appending(path: "sources")
        let target = staging.appending(path: "renderers/vkd3d")
        let wine = target.appending(path: "wine")
        let unix = wine.appending(path: "x86_64-unix")
        for file in ["x86_64-windows/metalvulkan.dll", "i386-windows/metalvulkan.dll", "x86_64-unix/metalvulkan.so"] {
            let destination = wine.appending(path: file)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: sources.appending(path: "module/lib/wine/\(file)"), to: destination)
        }
        for library in ["metalvulkan.so", "metalvulkan/libMoltenVK.dylib",
                        "metalvulkan/libmetalirconverter.dylib", "metalvulkan/libdxbcconverter.dylib"] {
            try Shell.run("/usr/bin/codesign", ["--verify", "--strict", unix.appending(path: library).path])
        }

        // Wine looks for builtins on WINEDLLPATH_PREPEND. Mark only the
        // overlay copies of these PE files, keeping all original archives intact.
        func overlay(_ names: [String], from source: String, arch: String) throws {
            for name in names {
                let relative = "\(arch)-windows/\(name).dll"
                try RendererStore.installBuiltin(from: sources.appending(path: "\(source)/\(relative)"),
                                                 to: wine.appending(path: relative))
            }
        }
        let dxvk = ["dxgi", "d3d11", "d3d10core", "d3d9", "d3d8"]
        try overlay(dxvk, from: "dxvk64", arch: "x86_64")
        try overlay(dxvk, from: "dxvk32", arch: "i386")
        try overlay(["d3d12", "d3d12core"], from: "vkd3d", arch: "x86_64")

        for folder in ["module", "dxvk64", "dxvk32", "vkd3d"] {
            let from = sources.appending(path: folder)
            let to = target.appending(path: "licenses/\(folder)")
            try fm.createDirectory(at: to, withIntermediateDirectories: true)
            for file in try fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)
                where file.lastPathComponent.hasPrefix("LICENSE") {
                try fm.copyItem(at: file, to: to.appending(path: file.lastPathComponent))
            }
        }
    }
}
