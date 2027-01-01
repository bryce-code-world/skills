# Research entries use an isolated registry, never the active claim index.
function studyLoad(  j,x,k,p) {
    studyFile="_档案管理/系统/资料包/探索与判断.json"
    probeFile="09-判断与验证/待探索的问题.md"
    if(studyFile in files) {
        load(root "/" studyFile)
        for(j=1;j<=nkeys;j++) {
            k=keys[j]
            if(split(k,p,SUBSEP)==1) {
                if(k!~/^(X|P|J)-[a-zA-Z0-9_-]+$/ || data[k,"id"]!=k) error("Invalid study record")
                studyIds[++ns]=k; studyUsed[tolower(k)]=1
            } else study[k]=data[k]
        }
        load(schema)
    }
}
function studyNew(prefix,names,  a,n,j) {
    need("id " names)
    if(id !~ ("^" prefix "-[a-zA-Z0-9_-]+$") || tolower(id) in studyUsed) error("Invalid or reused study ID")
    study[id,"id"]=id; study[id,"at"]=now; study[id,"version"]=pv+1; study[id,"status"]="pending"
    studyIds[++ns]=id
    n=split(names,a," ")
    for(j=1;j<=n;j++) study[id,a[j]]=q[a[j]]
}
function studyRef(x,prefix) {
    if(study[x,"id"]!=x || index(x,prefix "-")!=1 || study[x,"status"]~/^(stale|denied|stop)$/) error("Missing or invalid study reference")
    return x
}
function studyEvent(x) {
    if(row[x,"entity"]!~/^[ED]-/ || row[x,"status"]!="accepted" || !row[x,"occurrence"] ||
       row[row[x,"source"],"status"]!="active") error("Use a confirmed, independently identified event")
    return x
}
function rulePage(x) { return "09-判断与验证/判断/" study[x,"title"] ".md" }
function studyEdit(  a,b,x,p,j,r,c,key,good,repair,preserve) {
    need("id")
    if(op=="explore") {
        studyNew("X","kind left right difference support counter hypothesis")
        a=q["left"]; b=q["right"]
        if(q["kind"]!~/^0[3456]$/ || a==b || a!~/^S-/ || b!~/^S-/ ||
            row[a,"status"]!="active" || row[b,"status"]!="active") error("Two active sources required")
    } else if(op=="reflect") {
        x=studyRef(id,"X")
        if(study[x,"status"]!="pending" || q["decision"]!~/^(denied|unknown|corrected|endorsed)$/) error("Invalid reflection")
        if(q["decision"]=="corrected") { need("response"); study[x,"response"]=q["response"] }
        study[x,"status"]=q["decision"]; study[x,"reviewed"]=now
        if(q["decision"]!="endorsed") cursor("","")
    } else if(op=="rule") {
        studyNew("J","title exploration first second conditions hypothesis criterion confidence")
        titleOK(q["title"])
        x=studyRef(q["exploration"],"X")
        a=studyEvent(q["first"]); b=studyEvent(q["second"])
        if(study[x,"status"]!~/^(corrected|endorsed)$/ || row[a,"source"]!=study[x,"left"] ||
           row[b,"source"]!=study[x,"right"] || tolower(row[a,"occurrence"])==tolower(row[b,"occurrence"]) ||
           rulePage(id) in files) error("Use two distinct observations and a reviewed exploration")
        for(j=1;j<ns;j++) if(tolower(study[studyIds[j],"title"])==tolower(q["title"])) error("Duplicate title")
        study[x,"first"]=a; study[x,"second"]=b
        if(q["principle"]!="") {
            need("principle")
            if(row[q["principle"],"status"]!="accepted" || row[q["principle"],"entity"]!~/^CL-/) error("Link a confirmed personal statement")
            study[id,"principle"]=q["principle"]
        }
    } else if(op=="revise") {
        studyNew("J","previous basis reason conditions hypothesis criterion confidence")
        r=studyRef(q["previous"],"J"); p=studyRef(q["basis"],"P")
        if(study[p,"rule"]!=r || study[p,"quality"]!="observed" || study[r,"status"]=="revised" ||
           (q["conditions"]==study[r,"conditions"] && q["hypothesis"]==study[r,"hypothesis"])) error("Review results before revision")
        for(j=1;j<=ns;j++) {
            x=studyIds[j]
            if(study[x,"rule"]==r && study[x,"status"]=="pending") error("Finish pending tests first")
        }
        study[r,"status"]="revised"; study[id,"title"]=study[r,"title"]
    } else if(op=="predict") {
        studyNew("P","rule opportunity mode inputs expected baseline")
        r=studyRef(q["rule"],"J")
        if(study[r,"status"]!~/^(pending|retain)$/ || q["opportunity"]!~/^A-[a-zA-Z0-9_-]+$/ ||
            q["actual"]!="" || q["event"]!="" || q["quality"]!="") error("Use an unseen opportunity and current judgment")
        for(j=1;j<=count;j++) if(tolower(row[ids[j],"occurrence"])==tolower(q["opportunity"])) error("Known outcome")
        for(j=1;j<ns;j++) if(tolower(study[studyIds[j],"opportunity"])==tolower(q["opportunity"])) error("Repeated test")
        if(study[r,"status"]=="retain") resetJudgment(r)
        if(study[r,"previous"]!="") {
            if(q["mode"]!~/^(repair|preserve)$/) error("Separate repair from preservation")
            need("original"); study[id,"original"]=q["original"]
        } else if(q["mode"]!="initial") error("Invalid initial test")
        p="09-判断与验证/检验/" substr(now,1,4) "/" study[r,"title"] "-" id ".md"
        if(p in files) error("Test exists")
        study[id,"path"]=p
    } else if(op=="reveal") {
        p=studyRef(id,"P")
        if(study[p,"status"]!="pending" || q["quality"]!~/^(observed|prompted|known|missing|no_chance)$/) error("Outcome not available")
        if(q["quality"]~/^(observed|prompted)$/ || q["event"]!="") {
            need("event actual")
            x=studyEvent(q["event"])
            if(row[x,"occurrence"]!=study[p,"opportunity"] || row[row[x,"source"],"recorded"]+0<=study[p,"version"]+0) error("Event must follow the sealed prediction")
            if(q["quality"]=="observed" && (!validDay(row[x,"occurred"]) || row[x,"occurred"]<substr(study[p,"at"],1,10) || row[x,"occurred"]>substr(now,1,10)))
                error("A late report of a past event is not a new observation")
            if(q["quality"]=="observed") for(j=1;j<=count;j++) {
                key=ids[j]
                if(row[key,"entity"]==row[x,"entity"] && row[row[key,"source"],"recorded"]+0<=study[p,"version"]+0) error("Correction is not a new opportunity")
            }
            if("x" q["actual"]!="x" (row[x,"outcome"]!=""?row[x,"outcome"]:row[x,"text"])) error("Outcome differs from the confirmed event")
            for(j=1;j<=ns;j++) {
                key=study[studyIds[j],"event"]
                if(key!="" && (row[key,"entity"]==row[x,"entity"] || row[key,"source"]==row[x,"source"])) error("Event or source already used")
            }
            study[p,"event"]=x; study[p,"actual"]=q["actual"]
        }
        study[p,"quality"]=q["quality"]; study[p,"revealed"]=now; study[p,"status"]="closed"
    } else if(op=="assess") {
        need("decision reason")
        r=studyRef(id,"J")
        if(study[r,"status"]=="pause" && q["decision"]=="resume") {
            study[r,"resumed"]=now " · " study[r,"conclusion"] " · " q["reason"]
            resetJudgment(r)
            return
        }
        if(study[r,"status"]!="pending" || q["decision"]!~/^(retain|revise|pause|stop)$/) error("Invalid judgment disposition")
        if(q["decision"]=="retain") {
            for(j=1;j<=ns;j++) {
                x=studyIds[j]
                if(study[x,"rule"]!=r) continue
                if(study[x,"status"]=="pending") error("Finish pending tests first")
                if(study[x,"status"]!="closed" || study[x,"quality"]!="observed") continue
                if("x" study[x,"expected"]!="x" study[x,"actual"]) error("Review counterexample first")
                good=1
                if(study[x,"mode"]=="repair" && "x" study[x,"original"]!="x" study[x,"actual"]) repair=1
                if(study[x,"mode"]=="preserve" && "x" study[x,"original"]=="x" study[x,"actual"]) preserve=1
            }
            if(!good || (study[r,"previous"]!="" && (!repair || !preserve))) error("Independent tests still needed")
        }
        study[r,"status"]=q["decision"]; study[r,"conclusion"]=q["reason"]; study[r,"assessed"]=now
    } else error("Unknown study action")
    if(id~/^X-/) extra=extra ",\"path\":" quote(probeFile) ",\"decision\":" quote(study[id,"status"])
}
function resetJudgment(r) {
    study[r,"status"]="pending"; delete study[r,"conclusion"]; delete study[r,"assessed"]
}
function studyInvalidate(  j,v,a,i,n,key,stale,f,k,nf2) {
    n=split("left right first second principle event exploration previous basis rule",a," ")
    for(j=1;j<=ns;j++) {
        v=studyIds[j]; stale=0
        for(i=1;i<=n;i++) {
            key=study[v,a[i]]
            if(key=="") continue
            if(i<=2?row[key,"status"]!="active":(i<=6?row[key,"status"]!="accepted":study[key,"status"]~/^(stale|denied)$/)) stale=1
        }
        if(stale) {
            study[v,"status"]="stale"
            if(study[study[v,"rule"],"status"]~/^(retain|pause|revise)$/) resetJudgment(study[v,"rule"])
            nf2=split("support counter difference hypothesis response conditions criterion confidence reason inputs expected original baseline actual conclusion resumed",f," ")
            for(k=1;k<=nf2;k++) delete study[v,f[k]]
        }
    }
}
function studyNeeds(v,  k,t,pending,bad,good,repair,preserve,needs) {
    for(k=1;k<=ns;k++) {
        t=studyIds[k]
        if(study[t,"rule"]!=v) continue
        if(study[t,"status"]=="pending") pending=1
        if(study[t,"status"]!="closed" || study[t,"quality"]!="observed") continue
        if("x" study[t,"expected"]!="x" study[t,"actual"]) { bad=1; continue }
        good=1
        if(study[t,"mode"]=="repair" && "x" study[t,"original"]!="x" study[t,"actual"]) repair=1
        if(study[t,"mode"]=="preserve" && "x" study[t,"original"]=="x" study[t,"actual"]) preserve=1
    }
    if(pending) needs="待揭晓、"
    if(bad) needs=needs "有反例待复核、"
    if(study[v,"previous"]!="") {
        if(!repair) needs=needs "还需纠正旧错、"
        if(!preserve) needs=needs "还需保留原有表现、"
    } else if(!good && !bad) needs=needs "等待独立机会、"
    sub(/、$/,"",needs)
    return (needs!=""?needs:"等待评估") " · " study[v,"criterion"]
}
function studySave(  labels,modes,outcomes,keys2,n,k,j,v,s,body,first,second,p,notes,wait,page,pages,title,r,raw,comma1,comma2,t,needTest,qname,field,m) {
    studyInvalidate()
    labels["pending"]="待核对"; labels["denied"]="本人否定"; labels["unknown"]="本人暂不确定"; labels["corrected"]="本人修正"
    labels["endorsed"]="本人认可这一对照"; labels["stale"]="已失效"; labels["retain"]="限定使用"; labels["revise"]="需要修订"
    labels["pause"]="暂缓"; labels["stop"]="停用"; labels["revised"]="已修订"; labels["closed"]="已揭晓"
    modes["initial"]="首次检验"; modes["repair"]="纠正旧错"; modes["preserve"]="保留原有表现"
    outcomes["observed"]="独立观察"; outcomes["prompted"]="受过提示"; outcomes["known"]="结果已知"
    outcomes["no_chance"]="未出现机会"; outcomes["missing"]="过程不完整"
    n=split("id at status version kind left right difference support counter hypothesis response reviewed title exploration first second conditions criterion confidence principle previous basis reason rule opportunity mode inputs expected baseline original path event actual quality revealed conclusion assessed resumed",keys2," ")
    raw="{"
    for(j=1;j<=ns;j++) {
        v=studyIds[j]; s=study[v,"status"]
        raw=raw comma1 quote(v) ":{"; comma1=","; comma2=""
        for(k=1;k<=n;k++) {
            field=keys2[k]
            if(study[v,field]=="") continue
            raw=raw comma2 quote(field) ":" quote(study[v,field]); comma2=","
        }
        raw=raw "}"
        if(v~/^X-/) {
            notes=notes "## " v " · " labels[s] "\n\n"
            if(s!~/^(stale|denied)$/) {
                notes=notes "差异 · " study[v,"difference"] "\n\n依据 · " study[v,"support"] "\n\n反例 · " study[v,"counter"] "\n\n待验证解释 · " study[v,"hypothesis"] "\n\n"
                if(study[v,"response"]!="") notes=notes "本人修正 · " study[v,"response"] "\n\n"
                notes=notes "对照 " study[v,"left"] " / " study[v,"right"] " · " study[v,"at"] "\n\n"
            }
        } else if(v~/^J-/) {
            page=rulePage(v); title=study[v,"title"]
            if(!(page in pages)) pages[page]="以下各版为模型假设，不能代替本人作决定。\n\n"
            pages[page]=pages[page] "## " v " · " labels[s] " · " study[v,"at"] "\n\n"
            if(s=="stale") continue
            p=study[v,"principle"]
            if(p!="") pages[page]=pages[page] "本人表述 · " linkTo(page,row[p,"path"],p) "\n\n"
            first=study[v,"first"]; second=study[v,"second"]
            if(first!="") pages[page]=pages[page] "观察 · " linkTo(page,row[first,"path"],first) " / " linkTo(page,row[second,"path"],second) " · " linkTo(page,probeFile,study[v,"exploration"]) "\n\n"
            else pages[page]=pages[page] "从 " study[v,"previous"] " 修订 · " study[v,"reason"] " · 依据 " linkTo(page,study[study[v,"basis"],"path"],study[v,"basis"]) "\n\n"
            pages[page]=pages[page] "适用条件 · " study[v,"conditions"] "\n\n模型推断 · " study[v,"hypothesis"] "\n\n对照标准 · " study[v,"criterion"] " · 把握 " study[v,"confidence"] "\n\n"
            if(study[v,"resumed"]!="") pages[page]=pages[page] "暂缓后恢复 · " study[v,"resumed"] "\n\n"
            if(study[v,"conclusion"]!="") pages[page]=pages[page] "评估 · " study[v,"assessed"] " · " study[v,"conclusion"] "\n\n"
            for(k=1;k<=ns;k++) {
                t=studyIds[k]
                if(study[t,"rule"]==v) pages[page]=pages[page] linkTo(page,study[t,"path"],t) " · " modes[study[t,"mode"]] " · " labels[study[t,"status"]] "\n\n"
            }
            if(s~/^(pending|pause|revise)$/) {
                needTest=studyNeeds(v)
                wait=wait "- " linkTo(queueFile,page,title) " · " v " · " labels[s] " · " needTest "\n"
            }
        } else {
            r=study[v,"rule"]; p=study[v,"path"]
            body="判断 " linkTo(p,rulePage(r),r) " · " labels[s] "\n\n"
            if(s!="stale") {
                body=body "## 事先记录 · " study[v,"at"] "\n\n" modes[study[v,"mode"]] " · " study[v,"opportunity"] " · " study[v,"inputs"] "\n\n"
                body=body "当前版 · " study[v,"expected"] " · 简单猜法 · " study[v,"baseline"] "\n\n"
                if(study[v,"original"]!="") body=body "原版 " study[r,"previous"] " · " study[v,"original"] "\n\n"
                if(study[v,"quality"]!="") {
                    body=body "## 结果 · " study[v,"revealed"] " · " outcomes[study[v,"quality"]] "\n\n"
                    t=study[v,"event"]
                    if(t!="") body=body "实际 · " study[v,"actual"] " · " linkTo(p,row[t,"path"],t) "\n\n"
                    if(study[v,"quality"]=="observed") {
                        for(k=1;k<=3;k++) {
                            m=(k==1?"expected":(k==2?"original":"baseline"))
                            if(study[v,m]!="") body=body (k==1?"当前版":(k==2?"原版":"简单猜法")) " · " ("x" study[v,m]=="x" study[v,"actual"]?"相符":"不符") "\n\n"
                        }
                    } else body=body "本次不计入独立验证。"
                }
            }
            view(p,body)
        }
    }
    if(notes!="") view(probeFile,notes)
    for(page in pages) { view(page,pages[page]); qname=queueFile }
    if(qname!="") view(queueFile,wait!=""?wait:"当前没有需要安排的独立复验。")
    change(studyFile,raw "}")
}
