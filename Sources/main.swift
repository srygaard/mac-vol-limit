import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

if CommandLine.arguments.count > 1 {
    warn("command-line options are not supported; edit \(ConfigFile.url.path) instead")
}

let watcher = DeviceWatcher()
let configFile = ConfigFile(queue: watcher.queue) { watcher.apply($0) }
watcher.start()
configFile.start()
dispatchMain()
