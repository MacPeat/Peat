import CryptoKit
import Foundation

// gogdl 1.3.1 deliberately matches a location by prefix, including sibling
// locations with longer names. Peat must handle the resulting false conflicts.
func gogSaves() throws {
    guard let path = value(after: "save-sync"), let name = value(after: "--name"),
          let timestamp = value(after: "--ts"), let seconds = Double(timestamp) else { exit(2) }
    let folder = checked(URL(fileURLWithPath: path))
    let cutoff = Date(timeIntervalSince1970: seconds)
    let failures = (try? String(contentsOf: home.appending(path: "fake-fail"), encoding: .utf8)) ?? ""
    let debug = args.contains("--debug")
    let naive = flag("fake-naive-dates")
    let dates = formatter(naive ? "yyyy-MM-dd'T'HH:mm:ss.SSS" : "yyyy-MM-dd'T'HH:mm:ss.SSSXXX", local: naive)
    let deleted = "aadd86936a80ee8a369579c3926f1b3c"
    func info(_ message: String) { log("[SAVES] INFO: \(message)") }
    func warn(_ message: String) { log("[SAVES] WARNING: \(message)") }
    if debug { log("[MAIN] DEBUG: Namespace(path='\(path)', dirname='\(name)', timestamp='\(timestamp)')") }
    try create(folder)
    let local = try listing(folder)
    if local.isEmpty { info("No files in directory") }
    info("Local files: \(local.count)")
    if debug { log("[urllib3.connectionpool] DEBUG: https://cloudstorage.gog.com:443 \"GET /v1/0/0 HTTP/1.1\" 200 None") }
    var entries = [Record]()
    var remote = [String: Date]()
    var downloadable = [String: Date]()
    for (file, date) in try listing(cloud) {
        let data = try Data(contentsOf: cloud.appending(path: file))
        let hash = data.isEmpty ? deleted : Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
        entries.append(["name": file, "hash": hash, "bytes": data.count, "last_modified": dates.string(from: date)])
        if file.hasPrefix(name) {
            let path = file.hasPrefix(name + "/") ? String(file.dropFirst(name.count + 1)) : file
            remote[path] = date
            if !data.isEmpty { downloadable[path] = date }
        }
    }
    if !entries.isEmpty {
        info("Files in cloud: \(entries.count)")
        if debug { log("[SAVES] DEBUG: Files: \(try json(entries))") }
    }
    func upload(_ file: String) throws {
        try copy(folder.appending(path: file), to: cloud.appending(path: "\(name)/\(file)"))
    }
    func download(_ file: String) throws {
        let source = cloud.appending(path: "\(name)/\(file)")
        if !FileManager.default.fileExists(atPath: source.path) || failures.split(whereSeparator: \.isWhitespace).contains("\(name)/\(file)") {
            log("[SAVES] ERROR: Downloading file failed")
            return
        }
        try copy(source, to: folder.appending(path: file), date: remote[file])
    }
    func done() {
        print(Date().timeIntervalSince1970, terminator: "")
        info("Done")
    }
    if !local.isEmpty, remote.isEmpty {
        info("No files in cloud, uploading")
        try local.keys.forEach(upload)
        return done()
    }
    if local.isEmpty, !remote.isEmpty {
        info("No files locally, downloading")
        try downloadable.keys.forEach(download)
        return done()
    }
    var changedLocal = local.filter { $0.value > cutoff }
    var changedRemote = downloadable.filter { $0.value > cutoff }
    if args.contains("--force-upload") {
        warn("Forcing upload")
        changedLocal = local
        changedRemote = [:]
    } else if args.contains("--force-download") {
        warn("Forcing download")
        changedRemote = downloadable
        changedLocal = [:]
    }
    switch (changedLocal.isEmpty, changedRemote.isEmpty) {
    case (false, true):
        if args.contains("--skip-upload") {
            warn("Refused to download files, newer files locally")
            print(timestamp)
            return
        }
        info("Uploading files")
        try changedLocal.keys.forEach(upload)
        for file in downloadable.keys where local[file] == nil {
            info("DELETING IN CLOUD \(file)")
            try? FileManager.default.removeItem(at: checked(cloud.appending(path: "\(name)/\(file)")))
        }
    case (true, false):
        if args.contains("--skip-download") {
            warn("Refused to upload files, newer files in the cloud")
            print(timestamp)
            return
        }
        info("Downloading files")
        try changedRemote.keys.forEach(download)
        for file in local.keys where remote[file] == nil {
            let url = checked(folder.appending(path: file))
            info("DELETING LOCALLY \(url.path)")
            try FileManager.default.removeItem(at: url)
        }
    case (false, false): warn("Files in conflict force downloading or uploading of files")
    case (true, true): info("Nothing to do")
    }
    done()
}
