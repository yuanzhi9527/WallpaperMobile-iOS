import sys
sys.path.insert(0, r"D:\Users\zjw\Documents\deepseek-harness\default-workspace\wallpapermobile-ios\Tools\probe")
import steam_client_ref as sc

s = sc.Steam("cmp1-hkg1.steamserver.net", log=lambda *a: None)
s.hello(); s.logon_anonymous()
job = s.next_job()
req = (sc.w_varint(1,1)+sc.w_varint(2,1)+sc.w_varint(3,2)+sc.w_varint(5,sc.APP_ID)+sc.w_varint(37,1))
s.send(sc.EMSG_SERVICE_CALL, s.header(job=job, name="PublishedFile.QueryFiles#1"), req)
while True:
    for emsg, hdr, body in s.packets(30):
        if sc.g(hdr, 11) == job:
            print("emsg=%s eresult=%s fields=%s" % (emsg, sc.g(hdr, 13), [(f,w) for f,w,v in hdr]))
            print("body total=%s" % sc.g(sc.parse(body), 1))
            sys.exit(0)
