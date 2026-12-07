# FortiGate NGFW (PAYG) statt Azure Firewall im ALZ Hub & Spoke

Dieser Branch erweitert das ALZ-Portal-Deployment (`eslzArm`) um die Möglichkeit, im Hub-and-Spoke-Hub anstelle der Azure Firewall eine Fortinet FortiGate Next-Generation Firewall aus dem Azure Marketplace im Pay-as-you-go-Modell bereitzustellen. Die Azure Firewall bleibt als Standard erhalten; die Auswahl erfolgt über den neuen Parameter `firewallType` (`AzureFirewall` | `FortiGate`). Damit bleiben die Änderungen schlank und lassen sich weiterhin mit dem Upstream-Repository zusammenführen.

[![Deploy To Azure](https://learn.microsoft.com/azure/templates/media/deploy-to-azure.svg)](https://portal.azure.com/#blade/Microsoft_Azure_CreateUIDef/CustomDeploymentBlade/uri/https%3A%2F%2Fraw.githubusercontent.com%2Flittleoki%2FAzure-Enterprise-Scale%2Ffeature%2Ffortigate-ngfw-payg%2FeslzArm%2FeslzArm.json/uiFormDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Flittleoki%2FAzure-Enterprise-Scale%2Ffeature%2Ffortigate-ngfw-payg%2FeslzArm%2Feslz-portal.json)

Der Button setzt voraus, dass der Branch `feature/fortigate-ngfw-payg` auf GitHub gepusht und das Repository öffentlich lesbar ist, da Azure alle verlinkten Templates relativ zu `eslzArm.json` von `raw.githubusercontent.com` nachlädt.

## Architektur

Die FortiGate wird über das neue Template `resourceGroupTemplates/fortiGate.json` in die Hub-Ressourcengruppe ausgerollt, nachdem Hub-VNet, Gateways, Bastion, DNS Resolver und Hub-Peering fertig sind (gleiches Muster wie beim Bastion-Subnetz). Der angegebene Adressbereich (/20 bis /26) wird in vier gleich große Subnetze aufgeteilt: `snet-fgt-external`, `snet-fgt-internal`, `snet-fgt-hasync` und `snet-fgt-hamgmt`. Aus `10.100.0.0/24` werden so vier /26-Subnetze.

Im Modus Active/Passive (Standard, Fortinet-Referenzdesign) entstehen zwei FortiGate-VMs mit je vier NICs, ein FGCP-Cluster mit Unicast-Heartbeat über port3, ein externer Standard Load Balancer mit öffentlicher IP und Outbound-Regel sowie ein interner Standard Load Balancer mit HA-Ports-Regel. Beide Load Balancer prüfen über TCP 8008 (probe-response), welche Instanz aktiv ist. Jede Instanz erhält eine eigene Management-IP auf port4. Bei mindestens zwei gewählten Availability Zones liegen die Instanzen in Zone 1 und Zone 2, ansonsten in einem Availability Set.

Im Modus Single entsteht eine VM mit zwei NICs; die öffentliche IP hängt direkt an port1, die Verwaltung erfolgt über port2 aus dem internen Netz. Die Subnetze für HA-Sync und HA-Management werden trotzdem angelegt, damit ein späterer Wechsel auf Active/Passive ohne Umbau des Adressplans möglich ist.

Der interne Next Hop für benutzerdefinierte Routen ist in beiden Modi immer die vierte Adresse des internen FortiGate-Subnetzes (bei `10.100.0.0/24` also `10.100.0.68`). Im HA-Modus ist das die Frontend-IP des internen Load Balancers, im Single-Modus port2 der FortiGate. Spoke-UDRs werden, wie beim Original-ALZ mit Azure Firewall, nicht automatisch erstellt.

Bei zwei Regionen erhält das interne FortiGate-Subnetz jedes Hubs eine Route Table mit einer Route zum jeweils anderen Hub über dessen internen Next Hop. Die bisherigen Inter-Hub-Route-Tables der Azure Firewall werden bei FortiGate nicht ausgerollt.

## Bootstrap-Konfiguration

Die FortiGate erhält über `customData` eine Grundkonfiguration: Hostname, Interfaces, statische Routen (Default über port1, RFC1918 über port2, Azure-Probe-Adresse 168.63.129.16 über beide Seiten), Azure SDN Connector mit System Assigned Managed Identity (Reader auf der Hub-Ressourcengruppe) und im HA-Modus die FGCP-Konfiguration. Firewall-Policies werden bewusst nicht angelegt. Wie eine Azure Firewall ohne Regelwerk blockiert die FortiGate damit zunächst sämtlichen Verkehr, bis die Policies definiert sind.

## Voraussetzungen

Vor dem ersten Deployment müssen die Marketplace-Bedingungen des gewählten Plans in der Connectivity-Subscription akzeptiert werden. Dafür liegt `prerequisites/Approve-FortiGateMarketplaceTerms.ps1` bei; alternativ per Azure CLI:

```
az vm image terms accept --publisher fortinet --offer fortinet_fortigate-vm --plan fortinet_fg-vm_payg_74_g2 --subscription <connectivitySubscriptionId>
```

Die verfügbaren Pläne und Versionen lassen sich mit `az vm image list --all --publisher fortinet --offer fortinet_fortigate-vm --output table` prüfen. Die Planbezeichnungen im Template folgen der aktuellen Fortinet-Nomenklatur (`fortinet_fg-vm_payg_<Version>[_g2]`) und sollten vor einem produktiven Rollout einmal gegen diese Liste abgeglichen werden.

Das Administrator-Passwort muss mindestens 12 Zeichen aus drei von vier Zeichenklassen enthalten; die Zeichen `\` und `-` sind nicht erlaubt. Als Benutzername sind `admin` und `root` durch Azure gesperrt.

## Neue Parameter in eslzArm.json

| Parameter | Standard | Bedeutung |
|---|---|---|
| `firewallType` | `AzureFirewall` | `FortiGate` ersetzt die Azure Firewall im Hub & Spoke (primär und sekundär) |
| `fortiGateDeploymentMode` | `ActivePassive` | `Single` oder `ActivePassive` |
| `fortiGateImagePlan` | `fortinet_fg-vm_payg_74_g2` | PAYG-Plan des Offers `fortinet_fortigate-vm` |
| `fortiGateImageVersion` | `latest` | Image-Version des Plans |
| `fortiGateVmSize` | `Standard_DS3_v2` | VM-Größe, HA benötigt 4 NICs |
| `fortiGateAdminUsername` | `fgtadmin` | Administrator |
| `fortiGateAdminPassword` | – | Administrator-Passwort (securestring) |
| `fortiGateMgmtSourceAddressPrefix` | `VirtualNetwork` | Erlaubte Quelle für HTTPS/SSH auf die Management-Interfaces |
| `subnetMaskForFgt` / `subnetMaskForFgtSecondary` | – | Adressbereich der FortiGate-Subnetze im primären bzw. sekundären Hub |

Die Namen lassen sich über `customResourceNames.fortiGateName` und `customResourceNames.fortiGateNameSecondary` überschreiben (Standard `fgt-<Präfix>-prod-<Region>`).

## Bekannte Einschränkungen

Die FortiGate-Option gilt nur für die Topologie Hub & Spoke (`enableHub = vhub`). Für Virtual WAN bleibt die Azure Firewall die einzige integrierte Option; FortiGate im vWAN-Hub (NVA im Virtual Hub bzw. FortiGate Cloud-native Firewall) ist nicht Teil dieses Branches. Die Option „Azure Firewall als DNS-Proxy“ entfällt bei FortiGate; die Spoke-VNets verwenden dann Azure-DNS bzw. den Private DNS Resolver. Wie beim bestehenden Bastion-Subnetz werden die FortiGate-Subnetze als Child-Ressourcen angelegt; ein erneutes Ausführen des kompletten Hub-Deployments würde sie aus der VNet-Definition entfernen wollen. Die Templates sind auf Syntax und Struktur geprüft, ein Test-Deployment in einer Sandbox-Umgebung steht noch aus.
