import Foundation
import SwiftUI

@main struct CoreTests {
    @MainActor static func main() throws {
        var checks = 0
        func expect(_ result: Bool, _ label: String) {
            guard result else { fatalError("未通过 " + label) }
            checks += 1
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ProfileStore(directory:root)
        let sample = Examples.profiles
        let fm = FileManager.default
        let suite = "ServerLensTests." + UUID().uuidString
        let pref = UserDefaults(suiteName:suite)!
        defer {
            try? fm.removeItem(at:root)
            pref.removePersistentDomain(forName:suite)
        }
        func mode(_ path: URL) throws -> Int {
            (try fm.attributesOfItem(atPath:path.path)[.posixPermissions] as! NSNumber).intValue & 0o777
        }

        expect(try store.load().isEmpty,"初次使用没有预置服务器")
        try store.save(sample,replacing:[])
        expect(try store.load() == sample,"四台连接按顺序读回")
        expect(try mode(root) == 0o700,"目录权限")
        expect(try mode(store.path) == 0o600,"文件权限")
        let before = try Data(contentsOf:store.path)
        expect((try? store.save([],replacing:[])) == nil,"并发修改不覆盖")
        expect(try Data(contentsOf:store.path) == before,"拒绝覆盖后文件不变")
        var invalid = sample[0]
        invalid.name = "\n"
        expect(!invalid.valid,"拒绝换行")
        invalid.name = "x"
        expect((try? ProfileStore.validate([sample[0],invalid])) == nil,"拒绝重复标识")
        var another = sample[1]
        another.name = sample[0].name
        expect((try? ProfileStore.validate([sample[0],another])) == nil,"拒绝重名")
        another.name = "test"
        another.connection = sample[0].connection
        expect((try? ProfileStore.validate([sample[0],another])) == nil,"拒绝重复连接")
        expect((try? store.save([sample[0],another],replacing:sample)) == nil,"拒绝损坏的列表")
        try fm.setAttributes([.posixPermissions:0o644],ofItemAtPath:store.path.path)
        expect((try? store.load()) == nil,"拒绝可被他人读取的配置")
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:store.path.path)

        func conn(_ host: String, user: String = "monitor", key: String = "id_ed25519", port: Int = 22) -> Connection {
            Connection(host:host,user:user,keyName:key,port:port)
        }
        for h in ["example.invalid","node-1","192.0.2.8","2001:db8::31","::1"] {
            expect(conn(h).isValid,"有效主机 \(h)")
        }
        for h in ["-V","my host","abc\n","node/1","a..b","::123::123","2001:db8::1\0tail","host:22","monitor@example.invalid"] {
            expect(!conn(h).isValid,"无效主机")
        }
        expect(!conn("node",port:0).isValid && !conn("node",port:65536).isValid,"端口范围")
        expect(!conn("node",key:"../mykey").isValid && !conn("node",key:"key.pub").isValid,"私钥仅限文件名")
        expect(!conn("node",user:"bad name").isValid,"用户名")
        let args = conn("node").arguments(history:true)
        expect(args.contains("BatchMode=yes") && args.contains("StrictHostKeyChecking=yes"),"主机校验与非交互")
        expect(args.contains("ForwardAgent=no") && args.contains("ClearAllForwardings=yes"),"禁用转发")
        expect(args.suffix(3) == ["--","node","/usr/bin/python3 -I -B - history"],"SSH 命令固定")
        expect(ServerProfile.cleanServices("nginx,  ssh，nginx\nworker@1") == ["nginx","ssh","worker@1"],"去重和分隔符")
        for bad in ["../bad","*.timer","a\nb",";ls","-opt","a/b","\""] {
            var p = sample[0]
            p.services = [bad]
            expect((try? Transport.payload(p)) == nil,"无效服务名")
        }
        let program = try Transport.payload(sample[0])
        expect(program.suffix(EmbeddedCollector.program.count) == EmbeddedCollector.program,"使用内置采集器")
        expect(!String(decoding:program,as:UTF8.self).contains(sample[0].connection.host),"脚本不传送主机参数")

        let now = 1_800_000_000
        let healthy = try Examples.sample(0,at:now)
        let full = try Examples.sample(2,at:now)
        func modified(_ edit: (NSMutableDictionary)->Void) throws -> Snapshot {
            let dict = try JSONSerialization.jsonObject(with:JSONEncoder().encode(healthy),
                                                        options:.mutableContainers) as! NSMutableDictionary
            edit(dict)
            return try Snapshot.parse(JSONSerialization.data(withJSONObject:dict))
        }
        expect(healthy.issues.isEmpty && healthy.overall == .good,"正常快照")
        expect(full.resources.diskPercent == 89 && full.overall == .warning,"容量预警")
        expect(healthy.resources.swapPercent == 0,"不使用交换空间")
        expect(healthy.serviceLevel("unknown") == .unknown,"缺失单元")
        expect(try modified { ($0["checks"] as! NSMutableDictionary)["failed"] = 1 }.overall == .warning,"失败单元")
        expect(try modified { ($0["checks"] as! NSMutableDictionary)["synced"] = false }.overall == .warning,"时间未同步")
        expect(try modified { $0["checks"] = ["systemd":false] }.overall == .good,"不支持 systemd")
        expect(try modified { $0["units"] = ["web.service":["state":"inactive"]] }.overall == .bad,"已停止的服务")
        expect(try modified { $0["units"] = ["web.service":[:]] }.overall == .unknown,"读取不完整")
        expect(try modified { ($0["resources"] as! NSMutableDictionary)["diskFree"] = 1 }.overall == .bad,"磁盘严重不足")
        expect(try modified { ($0["resources"] as! NSMutableDictionary)["available"] = 1 }.overall == .warning,"内存不足")
        for key in ["ram","cores","disk","interval"] {
            expect((try? modified { ($0["resources"] as! NSMutableDictionary)[key] = 0 }) == nil,"损坏的 \(key)")
        }
        expect((try? modified { $0["schema"] = 2 }) == nil,"版本不匹配")
        expect((try? Snapshot.parse(Data(repeating:0,count:262144))) == nil,"限制输出大小")
        expect((try? modified { $0["uptime"] = 2_000_000_000 }) == nil,"时间无效")
        expect((try? modified { $0["history"] = [["time":now+1,"ram":10,"cpu":10]] }) == nil,"未来的记录")
        expect((try? modified { $0["history"] = [["time":now-1,"ram":110,"cpu":10]] }) == nil,"历史值越界")

        let fleet = Fleet(store:store,start:false,defaults:pref)
        expect(fleet.servers.count == 4 && fleet.route == .all && !fleet.demo,"先展示全部主机")
        expect(fleet.metric == .online && fleet.rate == .normal,"默认显示")
        Examples.populate(fleet.servers)
        let first = fleet.servers[0], second = fleet.servers[1], last = fleet.servers[3]
        expect(fleet.online == 3 && fleet.attention == 2 && fleet.barText == "3/4","总览计数")
        expect(!last.current && last.snapshot != nil && last.failure == .cannotConnect,"断线保留快照")
        fleet.filter = .attention
        expect(fleet.visible.map(\.id) == [sample[2].id,sample[3].id],"只显示待查主机")
        fleet.search = "nAs"
        expect(fleet.visible.map(\.id) == [sample[2].id],"名称搜索")
        fleet.select(first,page:.trends)
        fleet.metric = .cpu
        expect(fleet.selected === first && fleet.barText == "19%","菜单栏和详情一致")
        fleet.select(second)
        expect(fleet.focused === second && fleet.barText == "48%" && fleet.selected?.page == .overview,"切换主机")
        let keep = second.series
        first.apply(.failure(.timeout),started:Date())
        expect(second.series == keep && second.current && !first.current,"故障不会覆盖另一台")
        fleet.select(first)
        expect(fleet.barText.isEmpty,"断线不显示旧的百分比")
        first.apply(.success(healthy),started:Date())
        let count = first.series.count
        first.apply(.success(healthy),started:Date())
        expect(first.series.count == count && first.current,"同一时间不重复")
        first.willSleep()
        first.didWake(now:Date().addingTimeInterval(900))
        expect(first.isStale && !first.current,"休眠过期")
        first.apply(.success(healthy),started:Date())
        expect(!first.isStale && first.current,"更新后恢复")
        let graph = GraphData(kind:.resources,span:.day,snap:healthy,all:first.series)
        expect(graph.nearest(x:533,width:550)?.time == now,"曲线定位最新点")
        expect(graph.nearest(x:1,width:550) == nil,"忽略坐标轴外")
        let gap = try modified { $0["uptime"] = 1000 }
        let times = [now-4000,now-2100,now-1200,now-500]
        let points = times.map { Sample(time:$0,cpu:5,ram:65,download:nil,upload:nil) }
        let g = GraphData(kind:.resources,span:.day,snap:gap,all:points)
        expect(g.segments(second:false,size:CGSize(width:500,height:180)).map(\.count) == [1,2,1],"重启和缺口断线")
        var renamed = first.profile
        renamed.name = "主机 A"
        try fleet.save(renamed)
        expect(fleet.selected === first && first.name == renamed.name && first.current,"改名保留历史")
        renamed.connection = conn("another.invalid")
        try fleet.save(renamed)
        expect(fleet.selected !== first && fleet.selected?.snapshot == nil,"更换地址清空旧数据")
        fleet.toggle(second)
        expect(fleet.active == 3 && fleet.servers[1].paused && fleet.servers[1].overall == .neutral,"单机暂停")
        let again = Fleet(store:store,start:false,defaults:pref)
        expect(again.route == .all && again.servers[1].paused && again.focusedID == renamed.id,"重启回首页并保留选择")
        fleet.toggle(fleet.servers[1])
        expect(fleet.active == 4,"恢复采集")
        fleet.remove(renamed.id)
        expect(fleet.servers.count == 3 && fleet.selected == nil && fleet.route == .all,"移除当前主机")
        expect(try store.load().count == 3,"移除已保存")
        let bytes = try Data(contentsOf:store.path)
        let demo = Fleet(store:store,start:true,demo:true,defaults:pref)
        expect(demo.servers.count == 4 && demo.servers.allSatisfy({!$0.enabled}) && !demo.canRefresh,"示例不发起采集")
        expect(!demo.editable && (try? demo.save(sample[0])) == nil,"示例不能改真配置")
        demo.remove(sample[1].id)
        expect(try Data(contentsOf:store.path) == bytes,"示例未写入配置")
        let badBytes = Data("bad".utf8)
        try badBytes.write(to:store.path)
        let failed = Fleet(store:store,start:false,defaults:pref)
        expect(failed.loadError != nil && !failed.editable && failed.servers.isEmpty,"配置损坏停止读取")
        expect((try? failed.save(sample[1])) == nil,"不覆盖损坏配置")
        expect(try Data(contentsOf:store.path) == badBytes,"损坏原件保留")
        expect(MonitorError.classify(Data("Host key verification failed.".utf8),status:255) == .hostKey,"主机指纹")
        expect(MonitorError.classify(Data("Permission denied (publickey)".utf8),status:255) == .denied,"拒绝登录")
        expect(MonitorError.classify(Data("Connection timed out".utf8),status:255) == .timeout,"超时")
        expect(!MonitorError.hostKey.retryable && !MonitorError.denied.retryable && MonitorError.timeout.retryable,"重试限制")
        print("Swift 检查通过 \(checks) 项")
    }
}
