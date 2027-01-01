# Schema 5 pages are independent of the installation and the review queue.
function readerSetup() {
    review="_档案管理/系统/资料包/候选处置索引.json"
    state="_档案管理/系统/资料包/state.json"
    matrixPath="_档案管理/信息版图.md"
    progressFile="_档案管理/访谈与回访.md"
    inboxFile="_档案管理/待确认.md"
    sourceFile="10-原件与访谈/资料索引.md"
    logFile="_档案管理/变更记录.md"
    timelineFile="07-经历与变化/人生时间线.md"
    historyPath="07-经历与变化/变化记录.md"
    actionFile="08-目标与约定/进行中.md"
    statusFile="_档案管理/未知与冲突.md"
    queueFile="09-判断与验证/等待复验.md"
    grantName["private"]="本人核对"; grantName["context"]="可按授权用于上下文"
    stateName["active"]="有效来源"; stateName["accepted"]="已确认"; stateName["historical"]="历史"
    stateName["superseded"]="已更正"; stateName["withdrawn"]="已撤回"; stateName["rejected"]="已拒绝"; stateName["support"]="补充依据"
    phases["waiting"]="待答复"; phases["promised"]="已约定"; phases["doing"]="进行中"
    phases["blocked"]="受阻"; phases["done"]="已完成"; phases["cancelled"]="已取消"
    kinds["baseline"]="初次记录"; kinds["correction"]="更正"; kinds["supplement"]="补录"
    kinds["cognition"]="认知变化"; kinds["reality"]="现实变化"
}
function titleOK(s) {
    if(s=="" || s ~ /[[:cntrl:]\/\\:*?"<>|#\[\]()%]|^[ .]|[ .]$/ || charCount(s)>60 ||
        tolower(s) ~ /^(con|prn|aux|nul|com[0-9]|lpt[0-9])([.]|$)/) error("Use a short, plain title.")
}
function readerTopic(t,  names) {
    if(t ~ /^04-人生经历\/0[23]-重要(事件|决策)\/([0-9][0-9][0-9][0-9]|年份待核实)$/) return "event"
    if(("legacy_claims",t) in data) return data["legacy_claims",t]
    if(("legacy",t) in data) { split(data["legacy",t],names,/\+/); return names[1] }
    return t
}
function domainOK(t,d,  k,a) {
    if(index(t,"/")) {
        split(t,a,"/")
        return "x" substr(a[1],1,2) "." substr(a[2],1,2)=="x" d
    }
    for(k in data) if(index(k,"legacy" SUBSEP)==1 && index("+" data[k] "+","+" t "+")) {
        split(substr(k,8),a,"/")
        if("x" substr(a[1],1,2) "." substr(a[2],1,2)=="x" d) return 1
    }
    return 0
}
function readerPath(e,t,title,day,prev,  key,path,yr,txt) {
    titleOK(title)
    key=readerTopic(t)
    if(!(("topics",key) in data) || ((e~/^[ED]-/) != (key=="event"))) error("Invalid topic or record type")
    yr=(day ~ /^[0-9][0-9][0-9][0-9]($|-)/?substr(day,1,4):"年份待核实")
    path=data["topics",key]
    if(key=="promise") {
        if(prev!="new") {
            if(row[prev,"entity"]!=e || row[prev,"topic"]!="promise") error("Different commitment")
            return row[prev,"path"]
        }
        sub(/<建立年>/,yr,path)
    } else if(key=="event") {
        sub(/<年>/,yr,path)
        sub(/<日期>/,validDay(day)?day:(yr=="年份待核实"?"日期待核实":yr),path)
    } else if(key=="daily") {
        if(!validDay(day)) error("A daily record needs a date")
        sub(/<年月>/,substr(day,1,7),path)
    }
    if(match(path,/<[^>]+>/)) path=substr(path,1,RSTART-1) title substr(path,RSTART+RLENGTH)
    return path
}
function readerFields(v,t,  key) {
    key=readerTopic(t)
    if(key=="promise" || q["phase"]!="") {
        if(key!~/^(promise|project|goal)$/ || !(q["phase"] in phases)) error("Invalid action phase")
        if(q["due"]!="" && !validDay(q["due"])) error("Invalid due date")
        row[v,"phase"]=q["phase"]; row[v,"due"]=q["due"]
    }
    if("speaker" in q) { need("speaker"); row[v,"speaker"]=q["speaker"] }
    if("occurrence" in q) {
        if(key!="event" || q["occurrence"]!~/^A-[a-zA-Z0-9_-]+$/) error("Invalid occurrence")
        if(row[q["previous"],"occurrence"]!="" && row[q["previous"],"occurrence"]!=q["occurrence"]) error("Cannot change occurrence")
        row[v,"occurrence"]=q["occurrence"]
    } else if(row[q["previous"],"occurrence"]!="") row[v,"occurrence"]=row[q["previous"],"occurrence"]
    if("outcome" in q) {
        need("outcome")
        if(!row[v,"occurrence"] || !index(q["text"],q["outcome"])) error("Outcome must be part of the event")
        row[v,"outcome"]=q["outcome"]
    }
}
function turnPath(  j,x,title,path) {
    title=(q["subject"]!=""?q["subject"]:"访谈")
    titleOK(title)
    for(j=1;j<=count;j++) {
        x=ids[j]
        if(index(x,"S-" q["session"] "-T-")==1) {
            if(q["subject"]!="" && row[x,"subject"]!=title) error("Session subject changed")
            return row[x,"path"]
        }
    }
    path="10-原件与访谈/访谈/" substr(q["session"],1,4) "/" substr(q["session"],1,10) "-" title ".md"
    if(path in files) path=substr(path,1,length(path)-3) "-" substr(q["session"],12) ".md"
    if(path in files) error("Interview already exists")
    return path
}
function hydrate(x,  rel,f,l,found) {
    rel=row[x,"path"]
    if(!(rel in files) || !pathOK(rel) || rel=="随手记.md") error("Missing record file")
    f=root "/" rel; hydrated[x]=1
    while((getline l < f)>0) if(l=="<!-- hello:entry " x " -->") {
        if((getline l < f)<=0 || !length(l)) error("Missing text")
        row[x,"text"]=l; found++
    }
    close(f)
    if(found!=1) error("Invalid record text")
}
function linkTo(src,dest,name,  n,m,a,b,j,h) {
    n=split(src,a,"/"); m=split(dest,b,"/"); j=1
    while(j<n && j<m && a[j]==b[j]) j++
    for(;n>j;n--) h=h "../"
    for(;j<=m;j++) h=h b[j] (j<m?"/":"")
    gsub(/%/,"%25",h); gsub(/ /,"%20",h); gsub(/\(/,"%28",h); gsub(/\)/,"%29",h)
    gsub(/#/,"%23",h); gsub(/\[/,"%5B",h); gsub(/\]/,"%5D",h)
    gsub(/\[/,"【",name); gsub(/\]/,"】",name)
    return "[" name "](" h ")"
}
function pageName(rel) {
    sub(/^.*\//,"",rel); sub(/\.md$/,"",rel)
    return rel
}
function entries(rel,  j,v,body,from,by,when,src) {
    for(j=1;j<=count;j++) {
        v=ids[j]
        if(row[v,"path"]!=rel) continue
        if(v~/^S-/ && row[v,"session"]!="") {
            body=body "## " row[v,"turn"] " · " row[v,"session"] "\n\n"
            if(row[v,"status"]=="withdrawn") { body=body "已停止使用 · " v "\n\n"; continue }
            if(row[v,"prompt"]!="") body=body "提问 · " row[v,"prompt"] "\n\n"
            body=body "<!-- hello:entry " v " -->\n" row[v,"text"] "\n\n本人记录 · " row[v,"at"] " · " row[v,"scope"] " · " row[v,"sensitivity"] " · " v "\n\n"
        } else if(row[v,"entity"]!="" && row[v,"status"]~/^(accepted|historical)$/) {
            src=row[v,"source"]; from=src
            if(row[src,"medium"]=="" && (row[src,"path"] in files)) from=linkTo(rel,row[src,"path"],src)
            when=row[v,"occurred"]
            if(row[v,"until"]!="") when=when " 至 " row[v,"until"] " 前"
            by=(row[v,"speaker"]!="" ? row[v,"speaker"] : "见来源")
            body=body "## " row[v,"title"] "\n\n<!-- hello:entry " v " -->\n" row[v,"text"] "\n\n" kinds[row[v,"kind"]] " · " when " · 讲述人 " by " · 依据 " from "\n\n"
            if(row[v,"occurrence"]!="") body=body "机会 " row[v,"occurrence"] (row[v,"outcome"]!=""?" · 核对结果 " row[v,"outcome"]:"") "\n\n"
            if(row[v,"phase"]!="") body=body phases[row[v,"phase"]] " · 期限 " (row[v,"due"]!=""?row[v,"due"]:"未定") "\n\n"
            if(row[v,"cause"]!="") body=body "变化依据 · " row[v,"cause"] "\n\n"
            body=body "记录 " row[v,"at"] " · 确认 " row[v,"confirmed"] " · " row[v,"scope"] " · " row[v,"sensitivity"] " · " row[v,"entity"] " · " v "\n\n"
        }
    }
    if(!length(body)) body="相关条目已更正或撤回 · " now
    sub(/\n+$/,"",body)
    view(rel,body)
}
function readerAttachment(   j,sid,rel,base,n,parts,ref,links,note,body,fileExt,realExt) {
    need("name sha256")
    titleOK(q["name"])
    fileExt=q["name"]; realExt=ENVIRON["HELLO_MATERIAL"]
    sub(/^.*\//,"",realExt)
    fileExt=(index(fileExt,".")?substr(fileExt,match(fileExt,/\.[^.]*$/)):"")
    realExt=(index(realExt,".")?substr(realExt,match(realExt,/\.[^.]*$/)):"")
    if(materialHash=="" || materialHash!=q["sha256"] || tolower(realExt)!=tolower(fileExt)) error("Review selected file")
    if(op=="original") {
        need("category year")
        titleOK(q["category"])
        if(q["year"]!~/^([0-9][0-9][0-9][0-9]|年份待核实)$/) error("Invalid year")
        for(j=1;j<=count;j++) if(row[ids[j],"hash"]==materialHash) error("Already registered source")
        rel="10-原件与访谈/原件/" q["category"] "/" q["year"] "/" q["name"]
        sid="S-file-" pv
        remember(sid)
        row[sid,"at"]=now; row[sid,"path"]=rel; row[sid,"hash"]=materialHash
        row[sid,"original"]=q["name"]; row[sid,"status"]="active"; row[sid,"scope"]="private"
        row[sid,"sensitivity"]="high"; row[sid,"recorded"]=pv+1
        extra=",\"source\":" quote(sid)
    } else {
        need("purpose edition audience evidence feedback")
        titleOK(q["purpose"]); titleOK(q["edition"])
        base="11-应用成果/" q["purpose"] "/" q["edition"]
        if(q["audience"]!="self" || tolower(q["name"])=="说明.md" || q["evidence"]!~/^C-[a-zA-Z0-9_-]+( C-[a-zA-Z0-9_-]+)*$/)
            error("Private output needs confirmed references")
        for(j in files) if(index(tolower(j),tolower(base "/"))==1) error("Use a new edition")
        rel=base "/" q["name"]; note=base "/说明.md"
        n=split(q["evidence"],parts," ")
        for(j=1;j<=n;j++) {
            ref=parts[j]
            if(row[ref,"status"]!="accepted" || row[row[ref,"source"],"status"]!="active") error("Use current evidence")
            links=links "- " linkTo(note,row[ref,"path"],ref) " · " row[ref,"entity"] " · " row[ref,"source"] "\n"
        }
        body="# " q["purpose"] " · " q["edition"] "\n\n" linkTo(note,"首页.md","返回首页") "\n\n仅供本人 · 登记时有效 · " now " · 档案 v" pv
        body=body "\n\n" linkTo(note,rel,q["name"]) "\n\n## 使用依据\n\n" links "\n## 本人反馈\n\n" q["feedback"] "\n\n依据更正、撤回或超出使用范围时停用。外部副本须另行检查。"
        change(note,body)
    }
    if(!pathOK(rel) || (rel in files)) error("Invalid or occupied destination")
    staged[rel]=1
    extra=extra ",\"path\":" quote(rel)
    print rel "\t" materialHash "\tfile" >> copies; close(copies)
}

function readerViews(  j,key,rel,label,src,n,day,topic,todo,sources,actions,front,actionCount,task,alert,timeline,deltas,due,links,seen,group,title,paths,k,idx,order,part,notes,pendingN,item,dcount,dlist,rowtext,pendingSources,pendingS,clueN,clues,grants,access,stat,excerpt,intro,eventFile,href,managed,line,hand,hn) {
    for(rel in dirtyPage) entries(rel)
    day=substr(now,1,10)
    grants="当前采集模式 · " capture "\n仅列已登记的使用范围。private 仅供本人核对，context 还须条目已确认且来源有效。其他使用另行授权。\n\n"
    for(j=1;j<=count;j++) {
        key=ids[j]; rel=row[key,"path"]
        stat=row[key,"status"]
        if(row[key,"scope"]!="" && stat!="pending") {
            access=(stat~/^(active|accepted)$/?grantName[row[key,"scope"]]:"不可作为当前依据")
            grants=grants "- " key " · " (stat in stateName?stateName[stat]:stat) " · " access " · " row[key,"at"] "\n"
        }
        if(row[key,"status"]=="pending") {
            pendingN++
            label=(row[key,"domain"]!=""?"领域 " row[key,"domain"]:(row[key,"entity"]!=""?row[key,"entity"]:"来源"))
            if(key~/^S-/) {
                pendingS++
                pendingSources=pendingSources "- " (row[key,"medium"]=="" && rel in files?linkTo(inboxFile,rel,pageName(rel)):"待核来源") " · " key " · " row[key,"at"] "\n"
            } else {
                title=row[key,"title"]
                gsub(/\[/,"【",title); gsub(/\]/,"】",title); gsub(/</,"＜",title); gsub(/>/,"＞",title)
                item="- " title " · " key " · " label " · " row[key,"source"] " · " row[key,"at"] "\n"
                if(row[key,"domain"]!="" && row[key,"text"]!="") {
                    excerpt=row[key,"text"]
                    gsub(/\[/,"【",excerpt); gsub(/\]/,"】",excerpt); gsub(/</,"＜",excerpt); gsub(/>/,"＞",excerpt)
                    item=item "  > " excerpt "\n"
                }
                if(row[key,"type"]=="clue") { clues=clues item; clueN++ }
                else todo=todo item
            }
        }
        if(key~/^S-/) {
            label=((rel in files || rel in dirtyPage || rel in staged) && row[key,"medium"]=="" && row[key,"status"]!="withdrawn"?linkTo(sourceFile,rel,key):key)
            sources=sources "- " label " · " row[key,"at"] " · " row[key,"status"] " · " row[key,"scope"] "\n"
        }
        if(row[key,"status"]!~/^(historical|accepted)$/) continue
        topic=readerTopic(row[key,"topic"])
        if(topic~/^(event|career|stage|education|project|work|review)$/ || row[key,"origin"]!="")
            addEvent(key,"- " linkTo(timelineFile,rel,row[key,"title"]) " · " row[key,"entity"] "\n")
        if(row[key,"kind"]!="" && row[key,"kind"]!="baseline") {
            rowtext="- " row[key,"occurred"] " · " kinds[row[key,"kind"]] " · " linkTo(historyPath,rel,row[key,"title"]) " · 记录 " row[key,"at"] " · " key "\n"
            idx=++dcount
            while(idx>1 && dlist[idx-1]<rowtext) { dlist[idx]=dlist[idx-1]; idx-- }
            dlist[idx]=rowtext
        }
        if(row[key,"status"]=="accepted" && row[key,"phase"]~/^(waiting|doing|blocked|promised)$/) {
            task[++actionCount]=key
            if(row[key,"due"]!="") due[row[key,"due"]]++
        }
    }
    for(j=1;j<=actionCount;j++) {
        key=task[j];alert=""
        if(row[key,"due"]!="") {
            if(row[key,"due"]<day) alert=" · 已逾期"
            if(due[row[key,"due"]]>1) alert=alert " · 同日多项，请核对"
        }
        actions=actions "- " phases[row[key,"phase"]] " · " linkTo(actionFile,row[key,"path"],row[key,"title"]) " · " row[key,"due"] alert " · " row[key,"entity"] "\n"
    }
    view("_档案管理/授权与撤回.md",grants)
    if(actionCount || actionFile in files) view(actionFile,"更新于 " day "。以下按本次更新时的期限汇总。\n" actions)
    for(j=1;j<=eventCount;j++) timeline=timeline "- " events[j]
    for(j=1;j<=dcount;j++) deltas=deltas dlist[j]
    if(timelineFile in files) {
        eventFile=root "/" timelineFile
        while((getline line < eventFile)>0 && line!="<!-- hello:journal -->") intro=intro line "\n"
        close(eventFile)
    }
    for(rel in files) if(rel~/^07-经历与变化\/事件\/.+\.md$/ && !(rel in dirtyPage)) {
        href=linkTo(timelineFile,rel,pageName(rel))
        if(index(intro,substr(href,index(href,"](")))) continue
        eventFile=root "/" rel; managed=0
        while((getline line < eventFile)>0) if(line=="<!-- hello:journal -->") managed=1
        close(eventFile)
        if(!managed) {
            split(rel,part,"/")
            rowtext="- " part[3] " · " href " · 手工记录\n"
            idx=++hn
            while(idx>1 && hand[idx-1]>rowtext) { hand[idx]=hand[idx-1]; idx-- }
            hand[idx]=rowtext
        }
    }
    for(j=1;j<=hn;j++) timeline=timeline hand[j]
    if(timeline!="" || timelineFile in files) view(timelineFile,timeline)
    if(deltas!="" || historyPath in files) view(historyPath,deltas)
    if(pendingN || inboxFile in files) view(inboxFile,"按编号预览后再决定。线索需要补充证据，跳过的项目继续保留。\n\n[候选表述](#候选表述) " (pendingN-pendingS-clueN) " 项　[线索](#线索) " (clueN+0) " 项　[待核来源](#待核来源) " (pendingS+0) " 项\n\n## 候选表述\n\n" todo "\n## 线索\n\n" clues "\n## 待核来源\n\n" pendingSources)
    if(sources!="" || sourceFile in files) view(sourceFile,sources)
    if(question!="" || focus!="" || progressFile in files || op~/^(turn|pause|mark)$/)
        view(progressFile,"访谈版本 " cv " · " (focus!=""?focus:"暂无指定主题") " · 连续 " (streak+0) " 轮\n下一问 · " (question!=""?question:"尚未安排") "\n需复核的范围见[信息版图](信息版图.md)。")
    if(op~/^(extract|withdraw|reject|accept|mark|refresh|propose)$/) writeChecks()
    for(rel in files) seen[rel]=1
    for(rel in staged) seen[rel]=1
    front="更新于 " day " · 待核对 " (pendingN-pendingS-clueN) " 条表述、" (clueN+0) " 条线索、" (pendingS+0) " 份来源 · 已登记未结事项 " (actionCount+0) " 项\n\n"
    if("07-经历与变化/回顾/迁移前的个人全景.md" in seen) front=front "[从原来的个人全景读起](07-经历与变化/回顾/迁移前的个人全景.md)　[按时间回看](07-经历与变化/人生时间线.md)\n\n"
    links[1]=actionFile; links[2]=historyPath; links[3]=inboxFile; links[4]=statusFile; links[5]=progressFile; links[6]=queueFile
    for(j=1;j<=6;j++) if(links[j] in seen) front=front "- " linkTo("首页.md",links[j],pageName(links[j])) "\n"
    for(rel in seen) {
        if(rel!~/^(0[1-9]|1[01])-.+\.(md|csv)$/ || rel ~ /^10-.*\/(原件|访谈)\// || (rel ~ /^11-/ && rel !~ /\/说明\.md$/) ||
            rel==actionFile || rel==historyPath || rel==queueFile || (rel~/^07-.*\/事件\// && timelineFile in seen) ||
            (rel~/^09-.*\/检验\// && queueFile in seen)) continue
        idx=++n
        while(idx>1 && order[idx-1]>rel) { order[idx]=order[idx-1]; idx-- }
        order[idx]=rel
    }
    for(j=1;j<=n;j++) {
        rel=order[j]; split(rel,part,"/")
        if(part[1]!=group) {
            group=part[1]
            front=front "\n## " group "\n\n"
        } else front=front "　"
        label=(rel~/^11-/?part[2] " · " part[3]:pageName(rel))
        front=front linkTo("首页.md",rel,label)
        if(j==n || !index(order[j+1],group "/")) front=front "\n"
    }
    view("首页.md",front)
}
