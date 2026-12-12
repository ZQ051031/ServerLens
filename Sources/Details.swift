import SwiftUI

struct FindingsBlock: View {
    let title: String
    let items: [Finding]
    var body: some View {
        Panel {
            VStack(alignment:.leading,spacing:13) {
                TitleRow(title) {
                    Text("\(items.count) 项").font(.callout).foregroundStyle(Paint.muted)
                }
                ForEach(items) { item in
                    Divider()
                    HStack(alignment:.center, spacing:12) {
                        Text(item.title).lineLimit(2).help(item.title).font(.system(size:13.5,weight:.medium)).foregroundStyle(Paint.text)
                            .frame(width:153, alignment:.leading)
                        Text(item.detail).font(.system(size:13)).foregroundStyle(Paint.muted)
                            .fixedSize(horizontal:false,vertical:true).monospacedDigit()
                        Spacer(minLength:0)
                        StatusPill(level:item.level, label:item.level == .neutral ? "未提供" : nil)
                    }.accessibilityElement(children:.combine)
                }
            }
        }
    }
}

struct SystemChecks: View {
    let s: Snapshot
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            if s.issues.isEmpty {
                IssueCallout(title:"各项运行检查均已通过",
                             message:"当前可用的指标未见异常。未提供的指标会在下方单独标出。",
                             symbol:"checkmark.shield.fill", tint:Paint.green)
            } else {
                FindingsBlock(title:"优先查看",items:s.issues)
            }
            FindingsBlock(title:"资源余量",items:s.capacity)
            if !s.business.isEmpty { FindingsBlock(title:"关注的服务",items:s.business) }
            FindingsBlock(title:"系统状态",items:s.infrastructure)
            Note("仅检查系统可读的指标。服务处于运行状态不能证明业务请求一定能成功。")
            Panel {
                VStack(alignment:.leading,spacing:10) {
                    TitleRow("主机信息") { EmptyView() }
                    PairRow("系统",s.system)
                    PairRow("内核",s.kernel)
                    PairRow("最近启动",Fmt.full(s.at - s.uptime))
                    PairRow("默认网卡",s.resources.interface ?? "—")
                    PairRow("采集完成",Fmt.full(s.at) + " 本地时间")
                }
            }
        }
    }
}
