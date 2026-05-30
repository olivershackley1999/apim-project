// ---------------------------------------------------------------------------
// AI Gateway portfolio project - infrastructure step 1
// Provisions a single Azure API Management instance on the Basic v2 tier.
// The `az apim create` CLI command cannot create v2 tiers, so we deploy a
// template instead. This file is intentionally minimal: it stands up only the
// gateway. The Azure OpenAI resource and the API/policy wiring come later.
// ---------------------------------------------------------------------------

@description('Globally unique name for the APIM instance. Becomes <name>.azure-api.net')
param apimName string

@description('Azure region for the gateway. Defaults to the resource group region.')
param location string = resourceGroup().location

@description('Admin/publisher email shown on the developer portal. Use your own.')
param publisherEmail string

@description('Publisher organisation name shown on the developer portal.')
param publisherName string

resource apim 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: apimName
  location: location
  sku: {
    name: 'BasicV2'   // the fast-provisioning v2 SKU that supports the token-limit policy
    capacity: 1        // 1 scale unit is plenty for a demo
  }
  identity: {
    type: 'SystemAssigned'  // gives APIM its own Entra identity so it can call Azure OpenAI without keys
  }
  properties: {
    publisherEmail: publisherEmail
    publisherName: publisherName
  }
}

// Emitted so later steps can reference the gateway and grant its identity
// access to Azure OpenAI.
output apimResourceId string = apim.id
output apimPrincipalId string = apim.identity.principalId
output gatewayUrl string = apim.properties.gatewayUrl
