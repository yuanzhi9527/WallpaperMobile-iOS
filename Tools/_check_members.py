import os, re
ROOT = r"D:\Users\zjw\Documents\deepseek-harness\default-workspace\wallpapermobile-ios\WallpaperMobile"
files = {}
for dp,_,fs in os.walk(ROOT):
    for f in fs:
        if f.endswith(".swift"):
            p=os.path.join(dp,f); files[p]=open(p,encoding="utf-8").read()
alltext = "\n".join(files.values())

def members(cls):
    """Collect declared member names inside a type by brace matching."""
    names=set()
    for m in re.finditer(r"\b(?:final class|class|struct|actor|enum)\s+"+cls+r"\b[^{]*\{", alltext):
        i=m.end()-1; depth=0
        while i < len(alltext):
            if alltext[i]=="{": depth+=1
            elif alltext[i]=="}":
                depth-=1
                if depth==0: break
            i+=1
        body=alltext[m.end():i]
        names |= set(re.findall(r"\b(?:let|var|func)\s+(\w+)", body))
        names |= set(re.findall(r"\bcase\s+(\w+)", body))
        names |= set(re.findall(r"func\s+(\w+)", body))
    return names

stores = {"library": members("LibraryStore"), "account": members("AccountStore"),
          "downloads": members("DownloadManager"), "discover": members("DiscoverModel")}
bad=[]
for name,decl in stores.items():
    used=set(re.findall(r"\bapp\."+name+r"\.(\w+)", alltext))
    for u in sorted(used):
        if u not in decl:
            bad.append(f"app.{name}.{u}  (declared: {sorted(decl)[:0] or 'MISSING'})")
print("declared counts:", {k:len(v) for k,v in stores.items()})
print("missing members:", bad if bad else "none")

# also AppModel members
appm = members("AppModel")
used_app = set(re.findall(r"\bapp\.(\w+)", alltext))
missing_app = sorted(u for u in used_app if u not in appm and u not in stores)
print("AppModel missing:", missing_app if missing_app else "none")
