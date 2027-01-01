# Native interview helpers; loaded alongside journal.awk.
function reviewDate(   y,m,d,day) {
    if (!("since" in q)) return ""
    if(!validDay(q["since"])) error("Invalid review date")
    y=substr(q["since"],1,4)+0; m=substr(q["since"],6,2)+0; d=substr(q["since"],9,2)+0
    m+=(q["trigger"]=="first"?1:(q["trigger"]=="quarterly"?3:0))
    if(m>12) { y++; m-=12 }
    if(y>9999) error("Date out of range")
    do { day=sprintf("%04d-%02d-%02d",y,m,d--) } while (!validDay(day))
    return ",\"due\":" quote(day)
}
function matrix(  path,line,mark,template,ref,c,n,i,key,proof,status,valid,changed,ready,full,foundMark,related,states,sep,total,body,prev,outline,todo,checkList,comma2,changesList,s,x) {
    path=root "/" matrixPath
    while((getline line < path)>0) prev[++n]=line
    close(path)
    if(n==3 && prev[1]=="# 主题覆盖矩阵" && prev[2]=="" && prev[3]=="主题编号、覆盖状态和最低证据") n=0
    ready=full="true"; states="{"
    while((getline template < matrixTemplate)>0) {
        i++; line=n?prev[i]:template
        if((!reader || split(template,ref,/ \| /)==7) && template ~ /^\| ([a-z][a-z.-]*|O-[0-9][0-9][0-9]|[0-9][0-9]\.[0-9][0-9]) \| /) {
            split(template,ref,/ \| /)
            if(split(line,c,/ \| /)!=7 || ref[1]!=c[1] || ref[2]!=c[2] || ref[3]!=c[3] || ref[5]!=c[5]) error("Invalid topic mapping")
            key=substr(c[1],3); status=c[4]; proof=c[6]
            mark=(op=="mark" && ("x" key)==("x" id))
            if(mark) {
                need("id status")
                foundMark=1
                status=q["status"]; proof="—"
                related=(c[3]=="领域" && index("," c[5] ",","," focus ","))
                if(status~/^(declined|not_applicable)$/ && (focus=="" || id==focus || related)) cursor("","")
                if(status~/^(signals_only|partial|confirmed_minimum|deepened|conflicted)$/) {
                    need("evidence"); proof=q["evidence"]
                } else if(status!~/^(unknown|declined|not_applicable)$/) error("Invalid coverage status")
            }
            if(status!~/^(not_started|signals_only|partial|confirmed_minimum|deepened|unknown|conflicted|stale|declined|not_applicable)$/) error("Unknown coverage status")
            if(status~/^(signals_only|partial|confirmed_minimum|deepened|conflicted)$/) {
                valid=(row[proof,"status"]=="accepted" || (status!~/^(confirmed_minimum|deepened)$/ && row[proof,"status"]=="active"))
                if(!valid) {
                    if(mark) error("Active evidence required")
                    status="stale"
                }
            }
            if(mark || status!=c[4]) {
                line=c[1] " | " c[2] " | " c[3] " | " status " | " c[5] " | " proof " | " now " |"
                changed=1
            }
            if(reader && status~/^(conflicted|unknown|stale|declined|not_applicable|signals_only|partial)$/) flags=flags "- " key " · " status "\n"
            outline=outline "- " key " · " c[2] " · " status " · " proof "\n"
            if(status~/^(stale|conflicted|partial|unknown|signals_only)$/ ||
                (status=="not_started" && c[3]=="基线必答" && (op!="revisit" || q["trigger"]=="first"))) {
                checkList=checkList comma2 quote(key); comma2=","
            }
            states=states sep quote(key) ":" quote(status); sep=","; total++
            if(status!~/^(confirmed_minimum|deepened|not_applicable)$/) {
                full="false"
                if(c[3]=="基线必答" && status!="declined") ready="false"
            }
        } else if(line!=template) error("Unexpected matrix content")
        body=body (i==1?"":"\n") line
    }
    close(matrixTemplate)
    if(total!=(reader?232:48) || (n && n!=i)) error("Unexpected matrix layout")
    if(op=="mark" && !foundMark) error("Unknown topic or domain")
    if(op=="coverage") result(",\"states\":" states "},\"baseline_ready\":" ready ",\"coverage_complete\":" full)
    comma2=""
    for(i=1;i<=count;i++) {
        x=ids[i]
        if(row[x,"status"]=="pending") todo=todo " " x
        if(row[x,"status"]=="accepted" && row[x,"origin"]!="") {
            changesList=changesList comma2 quote(x); comma2=","
        }
    }
    if(op=="revisit") {
        if(q["trigger"]!~/^(first|quarterly|major)$/) error("Invalid trigger")
        result(reviewDate() ",\"trigger\":" quote(q["trigger"]) ",\"pending\":[" pendingList "],\"verify\":[" checkList "],\"changes\":[" changesList "]")
    }
    if(reader) { if(changed) change(matrixPath,body); return }
    view("个人信息版图.md",outline)
    gsub(/"/,"",checkList); gsub(/"/,"",changesList)
    view("09-档案管理/01-访谈与回访/回访计划.md","- 首次及季度复核 · " checkList "\n- 待确认 ·" todo "\n- 重大变化 · " changesList)
    if(changed) change(matrixPath,body)
}
function pace() {
    return ",\"focus\":" quote(focus) ",\"streak\":" (streak+0) ",\"checkpoint\":" (streak>=6?"true":"false")
}
function cursor(f,prompt,  nextCount) {
    nextCount=(f==""?0:(focus==f && streak<6?streak+1:1))
    focus=f; streak=nextCount; question=prompt; cv++
    extra=extra pace()
    if(!reader) view(progressFile,"版本 " cv " · " id " · " focus " " streak "\n下一问 " question)
}
function checkFocus(f,  line,ok) {
    while((getline line < matrixTemplate)>0) if(index(line,"| " f " | ")==1) ok=1
    close(matrixTemplate)
    if(!ok || f!~/^[a-z-]+$/) error("Unknown focus")
}
function readComparison(rel,  line,p) {
    p=root "/" rel; note=""; firstRef=secondRef=""; closed=0
    while((getline line < p)>0) {
        if(line~/^来源 S-[a-zA-Z0-9_-]+ S-[a-zA-Z0-9_-]+$/) {
            split(line,refs," "); firstRef=refs[2]; secondRef=refs[3]
        }
        if(line~/^状态 (denied|stale) /) closed=1
        note=note line "\n"
    }
    close(p)
}
function explore(  key,rel,status,a,b,dir,num) {
    need("id")
    if(id!~/^X-[0-9]+$/ || length(id)>18) error("Invalid exploration ID")
    for(key in files) if(key ~ ("^07-认知探索/[^/]+/" id "-对照.md$")) { rel=key; num++ }
    if(op=="explore") {
        need("kind left right difference support counter hypothesis")
        a=q["left"]; b=q["right"]
        if(num || q["kind"]!~/^0[3456]$/ || a==b || row[a,"status"]!="active" || row[b,"status"]!="active") error("Two active sources and unique ID required")
        for(key in data) if(index(key,"paths" SUBSEP "07-认知探索/" q["kind"] "-")==1) dir=substr(key,7)
        if(!dir) error("Unknown exploration directory")
        rel=dir id "-对照.md"; status="pending"
        note="# " id " · 私密探索\n来源 " a " " b "\n\n差异：" q["difference"] "\n依据：" q["support"] "\n反例：" q["counter"] "\n待验证解释：" q["hypothesis"] "\n"
    } else {
        if(num!=1) error("Missing or ambiguous exploration")
        readComparison(rel)
        if(closed || row[firstRef,"status"]!="active" || row[secondRef,"status"]!="active") error("Inactive exploration")
        status=q["decision"]
        if(status!~/^(denied|unknown|corrected|endorsed)$/) error("Invalid decision")
        if(status=="corrected") { need("response"); note=note "本人修正：" q["response"] "\n" }
        if(status!="endorsed") cursor("","")
    }
    change(rel,note "状态 " status " " now)
    extra=extra ",\"path\":" quote(rel) ",\"decision\":" quote(status)
}
function closeComparisons(  key) {
    for(key in files) if(key~/^07-认知探索\/0[3456]-[^/]+\/X-[0-9]+-对照.md$/) {
        readComparison(key)
        if(!closed && (firstRef==id || secondRef==id)) change(key,note "状态 stale " now)
    }
}

function shareable(x,  s) {
    s=row[x,"source"]
    return row[x,"scope"]=="context" && row[x,"sensitivity"]=="low" && row[s,"status"]=="active" && row[s,"scope"]=="context"
}
function brief(   x,old,out,j,fields2,n,k) {
    need("id package_id owner audience purpose expires")
    x=active[id]
    if(q["package_id"]!=pkg || q["owner"]!=subid || q["audience"]!=(op=="brief"?"local-ai":"self") ||
       !validDay(q["expires"]) || q["expires"]<=substr(now,1,10) || x=="" || !shareable(x) ||
       (validDay(row[x,"occurred"]) && row[x,"occurred"]>substr(now,1,10))) error("Not authorized")
    n=split("id package_id owner audience purpose expires text source confirmed occurred",fields2," ")
    for(j=1;j<=n;j++) {
        k=fields2[j]; out=out "," quote(k) ":" quote(j<=6?q[k]:row[x,k])
    }
    out=out ",\"candidate\":" quote(x) ",\"generated\":" quote(now) ",\"limit\":\"限本次用途，资料版本或授权变更即失效，禁止转发\""
    if(op=="reflection" && row[x,"origin"]!="") {
        old=row[row[x,"origin"],"previous"]
        if(row[old,"status"]=="historical" && shareable(old))
            out=out ",\"before\":" quote(row[old,"text"]) ",\"until\":" quote(row[old,"until"]) ",\"before_source\":" quote(row[old,"source"])
    }
    result(out)
}
