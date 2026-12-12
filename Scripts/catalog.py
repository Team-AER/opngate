from pathlib import Path
import json,xml.etree.ElementTree as E,re,collections
import sys
core, plugins = map(Path,sys.argv[1:])
src=core/'src/opnsense/mvc/app'
out=Path('App/Resources')
menus={}
def visit(e,path):
 if e.get('visibility')=='hidden':return
 name=e.get('VisibleName',e.tag)
 path=path+[name]
 if e.get('url') and '*' not in e.get('url'):
  menus[e.get('url')]=' / '.join(path)
 for c in e:visit(c,path)
for p in sorted(src.glob('models/OPNsense/*/Menu/Menu.xml')):
 for e in E.parse(p).getroot():visit(e,[])
forms={}
for p in sorted(src.glob('controllers/OPNsense/*/forms/*.xml')):
 key=p.parents[1].name+'/'+p.stem
 fs=[]
 raw=p.read_text()
 try:doc=E.fromstring(raw)
 except E.ParseError:doc=E.fromstring(re.sub(r'&(?![a-z]+;)', '&amp;',raw))
 for f in doc.iter('field'):
  fid=f.findtext('id','')
  typ=f.findtext('type','text')
  if not fid and typ!='header':continue
  fs.append([fid,(f.findtext('label') or fid.split('.')[-1]).strip(),typ])
 forms[key]=fs
print('Destinations',len(menus),collections.Counter(s.split(' / ')[0] for s in menus.values()))
print('Forms',len(forms),sum(bool(r[0]) for rows in forms.values() for r in rows),[k for k,v in forms.items() if not v])
print([s for s in menus.values() if s.startswith('Interfaces')])
print('legacy',[s for k,s in menus.items() if '.php' in k])


plugins_root=plugins
plugins={}
details={
'debug':'Debugging Tools|Package lifecycle and installed tooling inventory. No built-in settings page was identified.',
'frr':'FRRouting|General settings, BGP, OSPF, OSPFv3, BFD, RIP, route maps, prefix filters, redistribution, static routes, diagnostics and logs.',
'isc-dhcp':'ISC DHCP|IPv4 and IPv6 lease tables, daemon state and logs. Per-interface settings and static maps use legacy PHP pages. Keep these separate from Kea.',
'relayd':'Relayd|Edit hosts, checks, tables, protocols and virtual servers. Verify backend health and read the log.',
'etpro-telemetry':'ET Pro Telemetry|Surface enrollment, consent, feed and rule download status inside intrusion detection. Respect provider terms.',
'q-feeds-connector':'Q-Feeds|Connector configuration, feeds, last sync and event review. Never display stored tokens.',
'stunnel':'Stunnel|General settings, certificate references, service bindings, health and logs.',
'dec-hw':'Deciso hardware|Available hardware facts only on compatible appliances. Hide unsupported sensors.',
'git-backup':'Git backup|Destination, credentials reference, retention and backup history via the configuration provider. Restore requires a separate review.',
'sftp-backup':'SFTP backup|Destination, verified host key, authentication and transfer history via the backup provider. Test the restore path separately.',
'vmware':'VMware tools|Package and service lifecycle on compatible guests. Show detected platform and actual daemon state.',
'sunnyvalley':'Sunny Valley repository|Repository installation, trust and package state. Enabling the source is optional. Downstream vendor software is outside this catalog.'}
for mf in sorted(plugins_root.glob('*/*/Makefile')):
 if not re.search(r'^PLUGIN_TIER\s*=\s*[12]\s*$',mf.read_text(errors='replace'),re.M):continue
 name=mf.parent.name
 pl=plugins[name]=[str(mf.parent.relative_to(plugins_root)),*details[name].split('|'),[],[]]
 for p in sorted(mf.parent.glob('**/forms/*.xml')):
  key=p.parents[1].name+'/'+p.stem
  fs=[]
  for f in E.parse(p).getroot().iter('field'):
   fid=f.findtext('id','')
   typ=f.findtext('type','text')
   if fid or typ=='header':fs.append([fid,(f.findtext('label') or fid.split('.')[-1]).strip(),typ])
  if key == 'Quagga/dialogEditRedistribution':
   for family in ['OSPF','OSPF6','BGP']:
    specialized='Quagga/dialogEdit'+family+'Redistribution'
    forms[specialized]=fs
    pl[3].append(specialized)
  else:
   forms[key]=fs
   pl[3].append(key)
 for p in sorted(mf.parent.glob('**/Menu/Menu.xml')):
  for f in E.parse(p).getroot().iter():
   if f.get('url') and f.get('visibility')!='hidden':pl[4].append(f.get('url'))
print('including plugins',len(forms),sum(bool(r[0]) for rows in forms.values() for r in rows))


mapping="""auth/user Auth/dialogUser Auth/dialogApiKey
auth/group Auth/dialogGroup
auth/priv Auth/dialogPriv
captiveportal CaptivePortal/dialogZone
core/hasync Core/hasyncSettings
core/snapshots Core/snapshot
core/tunables Core/tunable
core/initial_setup Core/wizard_deployment_type Core/wizard_general_info Core/wizard_network_wan Core/wizard_network_lan Core/wizard_root_password
cron Cron/dialogEdit
dhcrelay/relay DHCRelay/dialogRelay DHCRelay/dialogDest
diagnostics/dns_diagnostics Diagnostics/dns_diagnostics
diagnostics/netflow Diagnostics/netflow_capture
diagnostics/packet_capture Diagnostics/packetcapture
diagnostics/ping Diagnostics/ping
diagnostics/portprobe Diagnostics/portprobe
diagnostics/systemhealth Diagnostics/systemhealth
diagnostics/traceroute Diagnostics/traceroute
dnsmasq/settings#general Dnsmasq/general
dnsmasq/settings#domains Dnsmasq/dialogDomainOverride
dnsmasq/settings#hosts Dnsmasq/dialogHostOverride
dnsmasq/settings#dhcpranges Dnsmasq/dialogDHCPrange
dnsmasq/settings#dhcpoptions Dnsmasq/dialogDHCPoption
dnsmasq/settings#dhcpboot Dnsmasq/dialogDHCPboot
dnsmasq/settings#dhcptags Dnsmasq/dialogDHCPtag
firewall/category Firewall/categoryEdit
firewall/filter Firewall/dialogFilterRule
firewall/d_nat Firewall/dialogDNatRule
firewall/npt Firewall/dialogNptRule
firewall/one_to_one Firewall/dialogOneToOneRule
firewall/source_nat Firewall/dialogSNatMode Firewall/dialogSNatRule
firewall/alias Firewall/geoIPSettings
firewall/group Firewall/groupEdit
hostdiscovery/settings#settings Hostdiscovery/general
ids IDS/generalSettings IDS/dialogRuleset IDS/dialogRule IDS/dialogUserDefined
ids/policy IDS/dialogPolicy IDS/dialogPolicyRule
ipsec/connections IPsec/dialogConnection IPsec/dialogChild IPsec/dialogLocal IPsec/dialogRemote
ipsec/key_pairs IPsec/dialogKeyPair
ipsec/pre_shared_keys IPsec/dialogPSK
ipsec/connections/settings IPsec/settings IPsec/dialogPool
ipsec/spd IPsec/dialogSPD
ipsec/vti IPsec/dialogVTI
kea/dhcp/ctrl_agent Kea/agentSettings
kea/dhcp/ddns Kea/ddnsSettings
kea/dhcp/v4 Kea/generalSettings4 Kea/dialogSubnet4 Kea/dialogReservation4 Kea/dialogOption4 Kea/dialogPeer4
kea/dhcp/v6 Kea/generalSettings6 Kea/dialogSubnet6 Kea/dialogReservation6 Kea/dialogPDPool6 Kea/dialogOption6 Kea/dialogPeer6
monit Monit/general Monit/services Monit/tests Monit/alerts
openvpn/client_overwrites OpenVPN/dialogCSO
openvpn/instances OpenVPN/dialogInstance OpenVPN/dialogStaticKey
openvpn/export OpenVPN/export_options
radvd/settings Radvd/dialogEntry
routes Routes/dialogEditRoute
routing/configuration Routing/dialogEditGateway
routing/gateway_groups Routing/dialogEditGatewayGroup
syslog Syslog/local Syslog/dialogDestination
trafficshaper#pipes TrafficShaper/dialogPipe
trafficshaper#queues TrafficShaper/dialogQueue
trafficshaper#rules TrafficShaper/dialogRule
trust/ca Trust/dialogCa
trust/cert Trust/dialogCert
trust/crl Trust/dialogCrl
trust/settings Trust/settings
unbound/acl Unbound/acl Unbound/dialogAcl
unbound/advanced Unbound/advanced
unbound/overrides Unbound/dialogHostOverride Unbound/dialogHostAlias
unbound/dot Unbound/dialogDot
unbound/dnsbl/index Unbound/dnsbl Unbound/dnsblTester
unbound/overview Unbound/dnsreporting
unbound/forward Unbound/forwarding
unbound/general Unbound/general
wireguard/general#configbuilder Wireguard/dialogConfigBuilder
wireguard/general#instances Wireguard/general Wireguard/dialogEditWireguardServer
wireguard/general#peers Wireguard/dialogEditWireguardClient"""
links={'/ui/'+s.split()[0]:s.split()[1:] for s in mapping.splitlines()}
for key in forms:
 if key.startswith('Interfaces/'):links['/ui/interfaces/'+key.split('/dialog')[1].lower()]=[key]
print('invalid menu',set(links)-set(menus),'invalid form',set(sum(links.values(),[]))-set(forms))
assert not set(links)-set(menus)
assert not set(sum(links.values(),[]))-set(forms)
# The aliases view declares its primary editor outside the static forms directory.
forms['Firewall/aliases']=[['alias.'+key,label,typ] for key,label,typ in [
 ('enabled','Enabled','checkbox'),('name','Name','text'),('type','Type','dropdown'),
 ('content','Members','text'),('description','Description','text')]]
links['/ui/firewall/alias'].insert(0,'Firewall/aliases')
payload={'pages':[{'id':u,'parts':n.split(' / '),'forms':links.get(u,[])} for u,n in sorted(menus.items(),key=lambda i:i[1])],
         'forms':{k:[{'key':key,'label':n,'kind':t} for key,n,t in rows] for k,rows in forms.items()},
         'plugins':{'os-'+k:{'name':v[1],'summary':v[2],'forms':v[3]} for k,v in plugins.items()}}
(out/'AdminCatalog.json').write_text(json.dumps(payload,indent=1,sort_keys=True,ensure_ascii=False)+'\n')
