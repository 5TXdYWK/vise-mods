import re, json, io
raw=open("Achievements.dll","rb").read()
text=raw.decode("utf-8", errors="replace")
pat=re.compile(r"(?<!\d)(\d{1,2})\t([^\n\t]{1,200})\t([^\n]{1,500})")
matches=list(pat.finditer(text))
groups=[];cur=[]
for m in matches:
    n=int(m.group(1))
    if n==1:
        if cur: groups.append(cur)
        cur=[m]
    elif cur and n==len(cur)+1:
        cur.append(m)
    else:
        if cur: groups.append(cur);cur=[]
if cur: groups.append(cur)
full=[g for g in groups if len(g)==54]
print("full",len(full))
for idx,g in enumerate(full):
    print(idx, "start",g[0].start(), ascii(g[0].group(2))[:80], "|", ascii(g[1].group(2))[:80])
json.dump([[{"id":int(m.group(1)),"name":m.group(2),"desc":m.group(3)} for m in g] for g in full], open("blocks.json","w",encoding="utf-8"), ensure_ascii=False, indent=1)
