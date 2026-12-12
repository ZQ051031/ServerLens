import Foundation

// 示例只在内存中生成。地址使用保留的 .invalid 后缀，示例的 Monitor 永远不发起 SSH。
enum Examples {
    static var profiles: [ServerProfile] {
        ["网站 · 上海","开发机 · 东京","家庭 NAS","测试机 · 新加坡"].enumerated().map { i, name in
            ServerProfile(name:name,connection:Connection(host:"node\(i).invalid",user:"demo",keyName:"demo",port:22),
                          services:["nginx","sshd"])
        }
    }

    static func sample(_ index: Int, at now: Int) throws -> Snapshot {
        let cpu = [18.6,48.2,8.3,23.8][index]
        let ram = [42.8,67.5,35.1,51.3][index]
        let disk = [36,61,89,50][index]
        let uptime = [842_000,42_000,3_502_600,175_000][index]
        let total = [4,8,16,2][index] * 1_073_741_824
        let bytes = [100,200,4000,40][index] * 1_000_000_000
        let rx = [153_000,3_620_000,420_000,5_300][index]
        let tx = [420_000,813_000,2_480_000,19_000][index]
        var history = [[String:Any]]()
        for minute in stride(from:1440,through:10,by:-10) {
            let t = Double(minute) / 27 + Double(index)
            let wave = sin(t) * 5 + cos(t * 2.4) * 2 + max(0,sin(t * 5.1)) * 9
            history.append(["time":now-minute*60, "cpu":max(0,cpu+wave),
                            "ram":ram+4*cos(t/2), "download":Int(Double(rx)*(1.2+sin(t))),
                            "upload":Int(Double(tx)*(1.2+cos(t)))])
        }
        let resources: [String:Any] = [
            "cpu":cpu,"wait":0.2,"steal":0.0,"cores":[2,4,8,2][index],"load":[0.43,0.41,0.52],
            "ram":total,"available":Int(Double(total)*(1-ram/100)),"swap":0,"swapFree":0,
            "disk":bytes,"diskFree":bytes/100*(100-disk),"diskUsed":bytes/100*disk,"inodes":8,
            "interval":1.0,"interface":"eth0","received":rx*3500,"sent":tx*3000,"download":rx,"upload":tx
        ]
        let unit: [String:Any] = ["state":"active","sub":"running","mode":"enabled","memory":25_125_000,
                                 "restarts":0,"since":12_000_000]
        let dict: [String:Any] = [
            "schema":1,"at":now,"uptime":uptime,"system":["Debian 12","Ubuntu 24.04","Debian 13","Ubuntu 22.04"][index],
            "kernel":"6.8.0","resources":resources,"history":history,
            "units":["nginx.service":unit,"sshd.service":unit],
            "checks":["systemd":true,"failed":0,"synced":true]
        ]
        return try Snapshot.parse(JSONSerialization.data(withJSONObject:dict))
    }

    @MainActor static func populate(_ list: [Monitor]) {
        let now = Int(Date().timeIntervalSince1970)
        for (i,m) in list.enumerated() {
            if let s = try? sample(i,at:now - (i == 3 ? 1100 : i * 3)) {
                m.apply(.success(s),started:Date())
            }
            if i == 3 { m.apply(.failure(.cannotConnect),started:Date()) }
        }
    }
}
