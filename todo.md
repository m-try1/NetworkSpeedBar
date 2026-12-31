# TODO
- [ ] [agent] 在 Mac 上试着去掉 `NetworkMonitor.swift` 里的 `import CoreWLAN`
  - 读代码没看到用到它的地方，去掉后 app 启动时少加载一个框架；要能编译并通过 `swift test` 才算
