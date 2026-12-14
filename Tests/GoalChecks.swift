import Foundation
func runGoalChecks() throws {
    func row(_ k: Kind,_ size: Int64,_ blocked: Bool = false) -> Line {
        Line(kind:k,bytes:size,count:1,reason:blocked ? "busy" : nil,paths:[])
    }
    let rows = [row(.slack,12),row(.notion,2),row(.chrome,5),row(.brew,7),row(.xcode,6,true)]
    precondition(StorageFacts.pick(rows,shortfall:0).isEmpty)
    precondition(StorageFacts.pick(rows,shortfall:6) == [.brew])
    precondition(StorageFacts.pick(rows,shortfall:12) == [.slack])
    precondition(StorageFacts.pick(rows,shortfall:14) == [.slack,.notion])
    precondition(StorageFacts.pick(rows,shortfall:100) == [.slack,.notion,.chrome,.brew])
    precondition(StorageFacts.pick(rows+rows,shortfall:2).isEmpty)
    precondition(StorageFacts.percent(Capacity(free:1,total:4)) == 25)
    precondition(StorageFacts.percent(Capacity(free:1,total:0)) == 0)
    precondition(StorageFacts.target(Int.max,total:42) == 42)
    precondition(StorageFacts.alertLevel(Capacity(free:5,total:100),trend:Trend(),target:0) == 3)
    precondition(StorageFacts.alertLevel(Capacity(free:35,total:100),trend:Trend(),target:50) == 2)
    precondition(StorageFacts.alertLevel(Capacity(free:85,total:100),trend:Trend(),target:50) == 0)
    print("Passed goal and alert checks.")
}
