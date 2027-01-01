# Gregorian dates and half-open validity intervals. No external date tool.
function validDay(day,  y,m,d,limit) {
    if(day!~/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) return 0
    y=substr(day,1,4)+0; m=substr(day,6,2)+0; d=substr(day,9,2)+0
    limit=(m==2 ? 28+(y%4==0 && (y%100!=0 || y%400==0)) : (m==4||m==6||m==9||m==11 ? 30 : 31))
    return y>0 && m>=1 && m<=12 && d>=1 && d<=limit
}
function checkYearCorrection(typ,e,title,day,topic,prev,p) {
    if(typ!="correction" || e!~/^[ED]-/ || title!=row[prev,"title"] || !validDay(day) ||
       (!reader && substr(topic,length(topic)-3)!=substr(day,1,4)) || (p in files)) error("Invalid year correction")
}
function stateOnDay(  j,v,day) {
    need("id date"); day=q["date"]
    if(id!~/^CL-[a-zA-Z0-9_-]+$/ || !validDay(day)) error("Invalid history query")
    for(j=1;j<=count;j++) {
        v=ids[j]
        if(row[v,"entity"]!=id || row[v,"status"]!~/^(accepted|historical)$/ ||
           row[row[v,"source"],"status"]!="active" || !validDay(row[v,"occurred"])) continue
        if(row[v,"occurred"]<=day && (!row[v,"until"] || row[v,"until"]>day))
            result(",\"text\":" quote(row[v,"text"]) ",\"source\":" quote(row[v,"source"]) ",\"candidate\":" quote(v))
    }
    result("")
}
function historyProposal(v,prev,  typ,day,e,old) {
    typ=(prev!="" ? "correction" : "baseline")
    if("kind" in q) { need("kind"); typ=q["kind"] }
    row[v,"kind"]=typ; day=q["occurred"]; e=q["entity"]
    if(day~/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && !validDay(day)) error("Invalid date")
    if(typ~/^(reality|cognition)$/) {
        if(prev=="" || e!~/^CL-/ || !validDay(day) ||
           (validDay(row[prev,"occurred"]) && day<=row[prev,"occurred"]) ||
           "x" q["text"]=="x" row[prev,"text"]) error("Invalid transition")
        if("cause" in q) { need("cause"); row[v,"cause"]=q["cause"] }
        row[v,"origin"]=v
    } else if(typ=="correction" && prev!="") {
        if(row[prev,"origin"]) {
            old=row[row[prev,"origin"],"previous"]
            if(!validDay(day) || (validDay(row[old,"occurred"]) && day<=row[old,"occurred"])) error("Invalid correction date")
            row[v,"origin"]=row[prev,"origin"]
        }
    } else if(typ=="supplement" && prev=="" && e~/^[ED]-/) {
        if(!validDay(day) || (!reader && substr(q["topic"],length(q["topic"])-3)!=substr(day,1,4))) error("Invalid backfill date")
    } else if(typ!="baseline" || prev!="") error("Invalid history kind")
}
function closePrevious(v,prev) {
    if(row[v,"kind"]~/^(reality|cognition)$/) {
        row[prev,"status"]="historical"; row[prev,"until"]=row[v,"occurred"]
    } else {
        row[prev,"status"]="superseded"
        if(row[prev,"origin"]) row[row[row[prev,"origin"],"previous"],"until"]=row[v,"occurred"]
    }
}
function personalChanges(  j,v,start,old,label,cause,body,path,p,line,head) {
    for(j=1;j<=count;j++) {
        v=ids[j]; start=row[v,"origin"]
        if(!start || row[v,"status"]!~/^(accepted|historical)$/) continue
        old=row[start,"previous"]
        if(row[old,"status"]!="historical" || row[row[start,"source"],"status"]!="active") continue
        label=(row[start,"kind"]=="reality" ? "现实变化" : "认知变化")
        cause=(row[start,"cause"]!="" ? row[start,"cause"] : "未知")
        body=body "- H-" start " · " row[v,"occurred"] " · " label " · " row[v,"topic"] " · " row[old,"text"] " → " row[v,"text"]
        body=body " · 原因 " cause " · " row[v,"entity"] " " old " → " v " · 来源 " row[old,"source"] " / " row[start,"source"] " / " row[v,"source"]
        body=body " · 记录 " row[start,"at"] " · 已确认 " row[v,"confirmed"] "\n"
    }
    if(historyPath!="04-人生经历/个人变化日志.md") error("Unexpected history destination")
    path=historyPath
    if(path in files) {
        p=root "/" path
        for(j=1;j<=3;j++) { if((getline line < p)<=0) break; head=head line "\n" }
        close(p)
        if(head!="# 个人变化日志\n\n<!-- hello:history -->\n") error("Unmanaged personal log")
    } else if(!body) return
    change(path,"# 个人变化日志\n\n<!-- hello:history -->\n" body)
}
function addEvent(v,line,  j,key) {
    key=row[v,"occurred"] " · " substr(line,3)
    for(j=++eventCount;j>1 && events[j-1]>key;j--) events[j]=events[j-1]
    events[j]=key
}
