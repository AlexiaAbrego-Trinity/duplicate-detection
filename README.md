# Duplicate Detection System — Medivest / Trinity CRM

A Salesforce-native feature that automatically detects duplicate Bill Line Items across Cases, providing real-time alerts at the line item, bill, and case levels. Built for **MVADM-185** by the Trinity Development Team.

---

## Table of Contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Custom Fields](#custom-fields)
- [Apex Layer](#apex-layer)
- [Lightning Web Components](#lightning-web-components)
- [Message Channel](#message-channel)
- [Trigger](#trigger)
- [Business Rules](#business-rules)
- [Deployment](#deployment)
- [Testing](#testing)

---

## Overview

The system runs automatically whenever a `Bill_Line_Item__c` record is inserted or updated. It compares the line item against all other line items for the same patient, classifies each match as **Exact** or **Potential**, and surfaces the results across three levels of the UI:

| Level | Component | Where it appears |
|---|---|---|
| Line Item | `trmDuplicateTriangle` | Bill Line Item record page |
| Bill | `trmBillDuplicateAlert` | Bill record page |
| Case | `trmCaseDuplicateAlert` + `trmCaseDuplicateContainer` | Case record page |

**Bidirectional tracking**: when Line Item A marks Line Item B as a duplicate, Line Item B's `Referenced_By__c` field is automatically updated to point back to A, so both sides of the relationship are always visible.

---

## Architecture

```
Trigger (BillLineItemDuplicateDetection)
    └── TRM_DuplicateDetectionHandler      ← recursion guard, routing
            ├── TRM_DuplicateDetectionService   ← business logic, SOQL, scoring
            │       └── TRM_DuplicateDetectionModels  ← DTOs shared across all layers
            └── TRM_CleanupDeletedReferencesQueueable  ← async cleanup on delete

TRM_DuplicateDetectionApi  ← @AuraEnabled methods called by LWC
    └── TRM_DuplicateDetectionService

LWC Components
    trmCaseDuplicateContainer
        ├── trmCaseDuplicateSummary
        └── trmCaseAllDuplicatesModal
    trmDuplicateTriangle         (line item page)
    trmBillDuplicateAlert        (bill page)
    trmCaseDuplicateAlert        (case page)
    trmLineItemDuplicateAlert    (line item page)

Lightning Message Channel: DuplicateCheckChannel__c
    Publisher: trmCaseDuplicateSummary
    Subscriber: trmCaseDuplicateAlert
```

---

## Custom Fields

### `Bill_Line_Item__c`

| Field API Name | Type | Purpose |
|---|---|---|
| `Duplicate_Status__c` | Picklist (`None` / `Potential` / `Exact`) | Current duplicate classification of the line item |
| `Duplicate_Confidence__c` | Number | Confidence score (0–100) of the match |
| `Matching_Records__c` | Long Text Area | JSON array of forward matches: `[{"recordId":"...","caseId":"..."}]` |
| `Referenced_By__c` | Long Text Area | JSON array of reverse matches: `[{"recordId":"...","caseId":"..."}]` |
| `Last_Duplicate_Check__c` | DateTime | Timestamp of the most recent detection run |

### `Bill__c`

| Field API Name | Type | Purpose |
|---|---|---|
| `Duplicate_Warning_Count__c` | Number | Count of line items on this Bill with `Duplicate_Status__c != 'None'` |

---

## Apex Layer

### `TRM_DuplicateDetectionModels`
Data Transfer Objects (DTOs) shared across the entire system. Key classes:
- **`DuplicateDataDTO`** — top-level response returned to LWC components; includes both forward (`matches`) and reverse (`referencedBy`) match lists.
- **`MatchDTO`** / **`CaseMatchDTO`** — individual match records with field-level comparison details, confidence score, and navigation IDs (`caseId`, `billId`).
- **`BulkProcessingResultDTO`** — aggregated result of a bulk trigger run.
- **`ConfigurationDTO`** — detection configuration: charge tolerance, date window, max results.

### `TRM_DuplicateDetectionService`
Core business logic. Key responsibilities:
- **`detectDuplicates()`** — single-record entry point (backward compatible).
- **`detectDuplicatesBulkified()`** — bulk entry point; reduces SOQL from ~200 to 2–3 queries for 100+ records.
- **`findExactMatches()`** — matches on Patient ID + Procedure Code + Charge Amount (±$0.01) + overlapping service dates. Excludes the source Bill to prevent same-case detection.
- **`findPotentialMatches()`** — relaxed match: Patient ID + Procedure Code only. Also excludes the source Bill.
- **`updateReferencedBy()`** — writes the reverse JSON entry into the matched record's `Referenced_By__c` field.
- **`removeReferencedBy()`** — removes stale JSON entries when a line item is deleted.

**Configuration constants** (hardcoded, to be moved to Custom Settings):

| Constant | Value |
|---|---|
| `CHARGE_TOLERANCE` | $0.01 |
| `DEFAULT_DATE_WINDOW_YEARS` | 5 |
| `MAX_MATCHES_RETURNED` | 50 |

### `TRM_DuplicateDetectionApi`
`@AuraEnabled` facade between LWC and the service layer. Key methods:

| Method | Cacheable | Description |
|---|---|---|
| `getDuplicateData(recordId)` | ✅ | Full duplicate data for a single line item |
| `getCaseDuplicateSummary(caseId)` | ✅ | Summary counts for the Case page |
| `getCaseAllDuplicateMatchesV2(caseId)` | ❌ | All duplicate matches grouped by line item for the Case modal |
| `getReferencedLineItemDetails(lineItemIds)` | ❌ | Full details for `Referenced_By__c` records |
| `triggerManualCheck(recordId)` | ❌ | Manually trigger detection for a single line item |
| `triggerBillDuplicateCheck(billId, caseId)` | ❌ | Trigger detection for all line items in a Bill |
| `getLineItemsForBill(billId)` | ✅ | List of line items with duplicate status for a given Bill |

### `TRM_DuplicateDetectionHandler`
Trigger handler implementing the **one-trigger-per-object** pattern:
- Static `isProcessing` flag prevents recursive execution.
- Routes `after insert` and `after update` events to the service layer.
- Routes `before delete` events to cleanup logic.
- Delegates bulk operations to `detectDuplicatesBulkified()`.

### `TRM_CleanupDeletedReferencesQueueable`
Asynchronous job (implements `Queueable`) that removes stale `Referenced_By__c` entries after a line item is deleted.
- Scoped to a single `Patient_Id__c` to avoid processing millions of records.
- Processes records in pages of **10,000** and auto-chains jobs for larger datasets.
- Triggered by `TRM_DuplicateDetectionHandler.handleBeforeDelete()`.

---

## Lightning Web Components

### `trmDuplicateTriangle`
**Page:** Bill Line Item record page

Visual indicator (triangle icon) embedded directly on the line item. Shows `Exact` (green) or `Potential` (yellow) status with hover tooltip showing confidence score and last check date. Clicking the icon navigates to the matching record or opens a comparison modal when multiple matches exist. Includes a **"Check for Duplicates"** button for manual re-runs.

### `trmLineItemDuplicateAlert`
**Page:** Bill Line Item record page

Simple banner alert displayed when the line item has been flagged:
> *"This line item has been detected as a potential duplicate."*

### `trmBillDuplicateAlert`
**Page:** Bill record page

Banner alert displayed when one or more line items on the Bill have been flagged:
> *"At least one line item in this bill has been detected as a potential duplicate."*

### `trmCaseDuplicateAlert`
**Page:** Case record page

Banner alert displayed when one or more line items across the Case's Bill have been flagged:
> *"At least one line item in this case has been detected as a potential duplicate."*

Subscribes to `DuplicateCheckChannel__c` to refresh automatically after a manual check is triggered.

### `trmCaseDuplicateContainer`
**Page:** Case record page

Orchestrator component. Manages state between `trmCaseDuplicateSummary` and `trmCaseAllDuplicatesModal` — handles the `viewallduplicates` event from the summary to open the modal, and the `refreshsummary` event from the modal to reload summary data.

### `trmCaseDuplicateSummary`
**Page:** Case record page (inside `trmCaseDuplicateContainer`)

Displays a summary table of all duplicate line items detected within the Case. Provides a **"View All Duplicates"** button that opens the full modal. Publishes to `DuplicateCheckChannel__c` after triggering a bill-level check. Uses `refreshApex` to stay in sync with data changes.

### `trmCaseAllDuplicatesModal`
**Page:** Case record page (opened by `trmCaseDuplicateContainer`)

Full-screen modal showing every duplicate match grouped by line item. Features:
- Tabs for **forward matches** (this line item is a duplicate of another) and **reverse matches** (another line item is a duplicate of this one).
- Filtering by match type (`Exact` / `Potential`).
- Navigation links to matching case records.
- CSS dimming of the background summary component when the modal is open (`filter: brightness(0.4)`).

---

## Message Channel

### `DuplicateCheckChannel__c`

Lightning Message Channel used to communicate duplicate check completion events across components that are not in a direct parent-child relationship (e.g., `trmCaseDuplicateSummary` → `trmCaseDuplicateAlert`).

| Field | Description |
|---|---|
| `billId` | The Bill that was checked |
| `caseId` | The Case associated with the Bill |
| `message` | Result message from the check |
| `source` | Component that triggered the check |

---

## Trigger

### `BillLineItemDuplicateDetection`
**Object:** `Bill_Line_Item__c`
**Events:** `after insert`, `after update`, `before delete`

| Event | Action |
|---|---|
| `after insert` | Runs duplicate detection for new line items |
| `after update` | Re-evaluates duplicate status when key fields change |
| `before delete` | Queries `Bill__r.Patient_Id__c` and enqueues cleanup of `Referenced_By__c` references |

---

## Business Rules

| Rule | Value / Behavior |
|---|---|
| Match scope | Same patient (`Patient_Id__c`) only |
| Exact match criteria | Same Procedure Code + Charge Amount within ±$0.01 + overlapping service dates |
| Potential match criteria | Same Procedure Code only (charge and dates not required) |
| Date window | 5 years (configurable) |
| Same-bill exclusion | Line items from the same Bill are **never** flagged against each other |
| Provider matching | **Disabled** |
| Max matches returned | 50 per line item |

---

## Deployment

### Prerequisites
- Salesforce CLI (`sf`) installed and authenticated to the target org.
- `sfdx-project.json` configured for API version 63.0+.

### Deploy to sandbox
```bash
sf project deploy start --target-org <sandbox-alias> \
  --metadata "ApexClass:TRM_DuplicateDetectionApi" \
  --metadata "ApexClass:TRM_DuplicateDetectionService" \
  --metadata "ApexClass:TRM_DuplicateDetectionModels" \
  --metadata "ApexClass:TRM_DuplicateDetectionHandler" \
  --metadata "ApexClass:TRM_CleanupDeletedReferencesQueueable" \
  --metadata "ApexTrigger:BillLineItemDuplicateDetection" \
  --metadata "LightningComponentBundle:trmDuplicateTriangle" \
  --metadata "LightningComponentBundle:trmBillDuplicateAlert" \
  --metadata "LightningComponentBundle:trmLineItemDuplicateAlert" \
  --metadata "LightningComponentBundle:trmCaseDuplicateAlert" \
  --metadata "LightningComponentBundle:trmCaseDuplicateContainer" \
  --metadata "LightningComponentBundle:trmCaseDuplicateSummary" \
  --metadata "LightningComponentBundle:trmCaseAllDuplicatesModal" \
  --metadata "LightningMessageChannel:DuplicateCheckChannel"
```

### Custom Fields
Custom fields on `Bill_Line_Item__c` and `Bill__c` must be deployed before or alongside the Apex classes:
```bash
sf project deploy start --target-org <sandbox-alias> \
  --metadata "CustomField:Bill_Line_Item__c.Duplicate_Status__c" \
  --metadata "CustomField:Bill_Line_Item__c.Duplicate_Confidence__c" \
  --metadata "CustomField:Bill_Line_Item__c.Matching_Records__c" \
  --metadata "CustomField:Bill_Line_Item__c.Referenced_By__c" \
  --metadata "CustomField:Bill_Line_Item__c.Last_Duplicate_Check__c" \
  --metadata "CustomField:Bill__c.Duplicate_Warning_Count__c"
```

---

## Testing

Five test classes provide coverage for the system:

| Test Class | Covers |
|---|---|
| `TRM_DuplicateDetectionServiceTest` | Service layer: exact/potential matching, bidirectional tracking, bulk processing, cleanup |
| `TRM_DuplicateDetectionApiTest` | API layer: all `@AuraEnabled` methods, input validation, error handling |
| `TRM_DuplicateDetectionModelsTest` | DTO constructors, default values, nested object initialization |
| `TRM_DuplicateDetectionHandlerTest` | Handler routing, recursion guard, bulk insert/update/delete flows |
| `TRM_CleanupDeletedRefsQueueableTest` | Queueable execution, job chaining, patient-scoped cleanup |

### Run all tests
```bash
sf apex run test --target-org <sandbox-alias> \
  --class-names TRM_DuplicateDetectionServiceTest \
  --class-names TRM_DuplicateDetectionApiTest \
  --class-names TRM_DuplicateDetectionModelsTest \
  --class-names TRM_DuplicateDetectionHandlerTest \
  --class-names TRM_CleanupDeletedRefsQueueableTest \
  --code-coverage --result-format human --wait 15
```

Each class must maintain **≥ 80% individual code coverage** before any production deployment.
