# Native interview helpers; loaded alongside journal.awk.
function matrix(  path,line,mark,template,ref,c,n,i,key,proof,status,valid,changed,ready,full,foundMark,related,states,sep,total,body,prev) {
    path=root "/" matrixPath
    while((getline line < path)>0) prev[++n]=line
    close(path)
    if(n==3 && prev[1]=="# 主题覆盖矩阵" && prev[2]=="" && prev[3]=="主题编号、覆盖状态和最低证据") n=0
    ready=full="true"; states="{"
    while((getline template < matrixTemplate)>0) {
        i++; line=n?prev[i]:template
        if(template ~ /^\| ([a-z.-]+|[0-9][0-9]\.[0-9][0-9]) \| /) {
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
            states=states sep quote(key) ":" quote(status); sep=","; total++
            if(status!~/^(confirmed_minimum|deepened|not_applicable)$/) {
                full="false"
                if(c[3]=="基线必答" && status!="declined") ready="false"
            }
        } else if(line!=template) error("Unexpected matrix content")
        body=body (i==1?"":"\n") line
    }
    close(matrixTemplate)
    if(total!=48 || (n && n!=i)) error("Unexpected matrix layout")
    if(op=="mark" && !foundMark) error("Unknown topic or domain")
    if(op=="coverage") result(",\"states\":" states "},\"baseline_ready\":" ready ",\"coverage_complete\":" full)
    if(changed) change(matrixPath,body)
}
function pace() {
    return ",\"focus\":" quote(focus) ",\"streak\":" (streak+0) ",\"checkpoint\":" (streak>=6?"true":"false")
}
function cursor(f,prompt,  nextCount) {
    nextCount=(f==""?0:(focus==f && streak<6?streak+1:1))
    focus=f; streak=nextCount; question=prompt; cv++
    extra=extra pace()
    view(progressFile,"版本 " cv " · " id " · " focus " " streak "\n下一问 " question)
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
