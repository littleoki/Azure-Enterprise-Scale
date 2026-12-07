<#
.SYNOPSIS
    Akzeptiert die Azure-Marketplace-Bedingungen fuer FortiGate-VM (Pay-as-you-go) in einer Subscription.

.DESCRIPTION
    Das ALZ-Deployment (eslzArm) kann im Hub-and-Spoke-Hub anstelle der Azure Firewall eine
    Fortinet FortiGate Next-Generation Firewall aus dem Azure Marketplace bereitstellen
    (Publisher "fortinet", Offer "fortinet_fortigate-vm", PAYG-Plan).

    Marketplace-Images mit Plan lassen sich per ARM nur bereitstellen, wenn die rechtlichen
    Bedingungen des jeweiligen Plans in der Ziel-Subscription einmalig akzeptiert wurden.
    Andernfalls bricht das Deployment mit "MarketplacePurchaseEligibilityFailed" bzw.
    "ResourcePurchaseValidationFailed" ab.

    Das Skript prueft fuer jeden angegebenen Plan den aktuellen Status und akzeptiert die
    Bedingungen nur dort, wo das noch nicht geschehen ist. Es unterstuetzt -WhatIf und -Confirm.

.PARAMETER SubscriptionId
    ID der Connectivity-Subscription (bzw. der Platform-Subscription bei ALZ "Single Platform"),
    in der die FortiGate bereitgestellt wird.

.PARAMETER Plan
    Ein oder mehrere Marketplace-Plaene des Offers "fortinet_fortigate-vm".
    Standard ist "fortinet_fg-vm_payg_74_g2", passend zum Standardwert im ALZ-Template.

.PARAMETER Publisher
    Marketplace-Publisher. Standard: fortinet

.PARAMETER Product
    Marketplace-Offer. Standard: fortinet_fortigate-vm

.EXAMPLE
    .\Approve-FortiGateMarketplaceTerms.ps1 -SubscriptionId 00000000-0000-0000-0000-000000000000

    Akzeptiert die Bedingungen fuer den Standardplan fortinet_fg-vm_payg_74_g2.

.EXAMPLE
    .\Approve-FortiGateMarketplaceTerms.ps1 -SubscriptionId 00000000-0000-0000-0000-000000000000 -Plan fortinet_fg-vm_payg_76_g2, fortinet_fg-vm_payg_74_g2 -WhatIf

    Zeigt an, fuer welche Plaene die Bedingungen akzeptiert wuerden, ohne Aenderungen vorzunehmen.

.EXAMPLE
    az vm image list --all --publisher fortinet --offer fortinet_fortigate-vm --output table

    Ermittelt (Azure CLI) die aktuell verfuegbaren Plaene und Image-Versionen.

.INPUTS
    Keine.

.OUTPUTS
    PSCustomObject je Plan mit Plan, Status und Accepted.

.NOTES
    Autor:            Sascha Graff
    Version:          1.0.0
    Erstellt:         07.12.2026
    Abhaengigkeiten:  PowerShell 7.2 oder hoeher
                      Az.Accounts (Anmeldung per Connect-AzAccount)
                      Az.MarketplaceOrdering
    Berechtigungen:   Owner oder Contributor auf der Ziel-Subscription
    Lizenz/Nutzung:   Die kommerzielle Nutzung, Weitergabe oder der Weiterverkauf dieses Skripts,
                      ganz oder in Teilen, ist ohne vorherige schriftliche Zustimmung des Autors
                      nicht gestattet. Die Nutzung erfolgt auf eigene Verantwortung und ohne Gewaehr.

.LINK
    https://learn.microsoft.com/powershell/module/az.marketplaceordering/set-azmarketplaceterms
#>

#Requires -Version 7.2
#Requires -Modules Az.Accounts, Az.MarketplaceOrdering

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param (
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$')]
    [string] $SubscriptionId,

    [Parameter()]
    [ValidateSet(
        'fortinet_fg-vm_payg_80_g2',
        'fortinet_fg-vm_payg_76_g2',
        'fortinet_fg-vm_payg_76',
        'fortinet_fg-vm_payg_74_g2',
        'fortinet_fg-vm_payg_74',
        'fortinet_fg-vm_payg_72'
    )]
    [string[]] $Plan = @('fortinet_fg-vm_payg_74_g2'),

    [Parameter()]
    [string] $Publisher = 'fortinet',

    [Parameter()]
    [string] $Product = 'fortinet_fortigate-vm'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Anmeldung pruefen und Kontext auf die Ziel-Subscription setzen
if (-not (Get-AzContext)) {
    throw 'Kein Azure-Kontext gefunden. Bitte zuerst mit Connect-AzAccount anmelden.'
}
$null = Set-AzContext -SubscriptionId $SubscriptionId
Write-Verbose "Kontext gesetzt auf Subscription $SubscriptionId"

foreach ($planName in $Plan) {
    try {
        $terms = Get-AzMarketplaceTerms -Publisher $Publisher -Product $Product -Name $planName -OfferType 'virtualmachine'
    }
    catch {
        Write-Warning "Plan '$planName' wurde im Marketplace nicht gefunden: $($_.Exception.Message)"
        [PSCustomObject]@{ Plan = $planName; Status = 'NichtGefunden'; Accepted = $false }
        continue
    }

    if ($terms.Accepted) {
        Write-Verbose "Bedingungen fuer '$planName' sind bereits akzeptiert."
        [PSCustomObject]@{ Plan = $planName; Status = 'BereitsAkzeptiert'; Accepted = $true }
        continue
    }

    if ($PSCmdlet.ShouldProcess("$Publisher/$Product/$planName in Subscription $SubscriptionId", 'Marketplace-Bedingungen akzeptieren')) {
        $result = $terms | Set-AzMarketplaceTerms -Accept
        [PSCustomObject]@{ Plan = $planName; Status = 'Akzeptiert'; Accepted = [bool]$result.Accepted }
    }
    else {
        [PSCustomObject]@{ Plan = $planName; Status = 'WhatIf'; Accepted = $false }
    }
}
