/**
 * @description API layer for Medivest Duplicate Detection System
 * @author Trinity Development Team
 * @date 2025-08-30
 * @version 2.0.0
 * 
 * This class follows Trinity design principles:
 * - Handle LWC interactions and validation
 * - @AuraEnabled methods with proper exception handling
 * - Input validation and sanitization
 * - Delegation to service layer for business logic
 * - Consistent error messaging for UI consumption
 */
public with sharing class TRM_DuplicateDetectionApi {
    
    /**
     * @description Get comprehensive duplicate data for a Bill Line Item record
     * @param recordId The Bill Line Item record ID
     * @return TRM_DuplicateDetectionModels.DuplicateDataDTO Complete duplicate information
     */
    @AuraEnabled(cacheable=true)
    public static TRM_DuplicateDetectionModels.DuplicateDataDTO getDuplicateData(Id recordId) {
        try {
            // Input validation
            if (recordId == null) {
                throw new AuraHandledException('Record ID is required');
            }
            
            // Validate record ID is for Bill_Line_Item__c
            String objectType = recordId.getSObjectType().getDescribe().getName();
            if (objectType != 'Bill_Line_Item__c') {
                throw new AuraHandledException('Invalid record type. Expected Bill Line Item.');
            }
            
            // Delegate to service layer
            return TRM_DuplicateDetectionService.getDuplicateData(recordId);
            
        } catch (AuraHandledException e) {
            // Re-throw AuraHandledException as-is
            throw e;
        } catch (Exception e) {
            // Wrap other exceptions for LWC consumption
            System.debug('TRM_DuplicateDetectionApi.getDuplicateData error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving duplicate data: ' + e.getMessage());
        }
    }
    
    /**
     * @description Get detailed information for referenced line items
     * MVADM-185: Used by modal to display full details of Referenced_By__c records
     * @param lineItemIdsObj List of Bill Line Item IDs (passed as Object from LWC)
     * @return List<Map<String, Object>> List of line item details with all necessary fields
     */
    @AuraEnabled
    public static List<Map<String, Object>> getReferencedLineItemDetails(Object lineItemIdsObj) {
        try {
            System.debug('MVADM-185 APEX: Received lineItemIdsObj = ' + lineItemIdsObj);

            // Input validation
            if (lineItemIdsObj == null) {
                System.debug('MVADM-185 APEX: lineItemIdsObj is null, returning empty list');
                return new List<Map<String, Object>>();
            }

            // Convert Object to List<String>
            List<String> lineItemIds = new List<String>();
            if (lineItemIdsObj instanceof List<Object>) {
                for (Object obj : (List<Object>) lineItemIdsObj) {
                    if (obj != null) {
                        lineItemIds.add(String.valueOf(obj));
                    }
                }
            }
            System.debug('MVADM-185 APEX: Converted to lineItemIds = ' + lineItemIds);

            if (lineItemIds == null || lineItemIds.isEmpty()) {
                System.debug('MVADM-185 APEX: lineItemIds is null or empty, returning empty list');
                return new List<Map<String, Object>>();
            }

            // Convert String IDs to Id type
            Set<Id> recordIds = new Set<Id>();
            for (String idStr : lineItemIds) {
                try {
                    recordIds.add((Id)idStr);
                } catch (Exception e) {
                    System.debug('Invalid ID format: ' + idStr);
                }
            }

            if (recordIds.isEmpty()) {
                return new List<Map<String, Object>>();
            }

            // Query line items with basic fields (no Case relationship yet)
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, Name,
                       CPT_HCPCS_NDC__c,
                       Charge__c,
                       Service_Start_Date__c,
                       Bill__c,
                       Bill__r.External_ID__c,
                       Duplicate_Status__c
                FROM Bill_Line_Item__c
                WHERE Id IN :recordIds
                WITH SECURITY_ENFORCED
            ];

            // Step 2: Query Cases to find which Case has each Bill (via BCN__c lookup)
            Set<Id> billIds = new Set<Id>();
            for (Bill_Line_Item__c item : lineItems) {
                if (item.Bill__c != null) {
                    billIds.add(item.Bill__c);
                }
            }

            Map<Id, Case> billToCaseMap = new Map<Id, Case>();
            if (!billIds.isEmpty()) {
                List<Case> relatedCases = [
                    SELECT Id, CaseNumber, BCN__c
                    FROM Case
                    WHERE BCN__c IN :billIds
                    WITH SECURITY_ENFORCED
                ];

                for (Case relatedCase : relatedCases) {
                    if (relatedCase.BCN__c != null) {
                        billToCaseMap.put(relatedCase.BCN__c, relatedCase);
                    }
                }
            }

            // Build response DTOs
            List<Map<String, Object>> results = new List<Map<String, Object>>();
            for (Bill_Line_Item__c item : lineItems) {
                Case relatedCase = billToCaseMap.get(item.Bill__c);

                Map<String, Object> dto = new Map<String, Object>{
                    'recordId' => item.Id,
                    'recordName' => item.Name,
                    'billExternalId' => item.Bill__r.External_ID__c,
                    'procedureCode' => item.CPT_HCPCS_NDC__c,
                    'chargeAmount' => item.Charge__c,
                    'serviceStartDate' => item.Service_Start_Date__c,
                    'caseId' => relatedCase != null ? relatedCase.Id : null,
                    'caseNumber' => relatedCase != null ? relatedCase.CaseNumber : null,
                    'matchType' => item.Duplicate_Status__c != null ? item.Duplicate_Status__c : 'Potential'
                };
                results.add(dto);
            }

            return results;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getReferencedLineItemDetails error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving referenced line item details: ' + e.getMessage());
        }
    }

    /**
     * @description Trigger manual duplicate check for a specific record
     * @param recordId The Bill Line Item record ID to check
     * @return String Success message
     */
    @AuraEnabled
    public static String triggerManualCheck(Id recordId) {
        try {
            // Input validation
            if (recordId == null) {
                throw new AuraHandledException('Record ID is required');
            }
            
            // Validate record ID is for Bill_Line_Item__c
            String objectType = recordId.getSObjectType().getDescribe().getName();
            if (objectType != 'Bill_Line_Item__c') {
                throw new AuraHandledException('Invalid record type. Expected Bill Line Item.');
            }
            
            // Query the record with required fields
            List<Bill_Line_Item__c> records = [
                SELECT Id, CPT_HCPCS_NDC__c, Charge__c, Service_Start_Date__c,
                       Service_End_Date__c, Bill__r.Patient_Id__c
                FROM Bill_Line_Item__c
                WHERE Id = :recordId
                WITH SECURITY_ENFORCED
                LIMIT 1
            ];
            
            if (records.isEmpty()) {
                throw new AuraHandledException('Record not found');
            }
            
            // Trigger duplicate detection via service layer
            TRM_DuplicateDetectionModels.BulkProcessingResultDTO result = 
                TRM_DuplicateDetectionService.detectDuplicates(records);
            
            // Check for errors
            if (result.errors > 0) {
                String errorMessage = 'Duplicate check completed with errors: ' + 
                    String.join(result.errorMessages, '; ');
                throw new AuraHandledException(errorMessage);
            }
            
            return 'Duplicate check completed successfully. Processing time: ' + 
                result.processingTimeMs + 'ms';
            
        } catch (AuraHandledException e) {
            // Re-throw AuraHandledException as-is
            throw e;
        } catch (Exception e) {
            // Wrap other exceptions for LWC consumption
            System.debug('TRM_DuplicateDetectionApi.triggerManualCheck error: ' + e.getMessage());
            throw new AuraHandledException('Error triggering duplicate check: ' + e.getMessage());
        }
    }
    
    /**
     * @description Get bulk duplicate status for multiple records
     * @param recordIds List of Bill Line Item record IDs
     * @return List<TRM_DuplicateDetectionModels.DuplicateDataDTO> Duplicate data for each record
     */
    @AuraEnabled(cacheable=true)
    public static List<TRM_DuplicateDetectionModels.DuplicateDataDTO> getBulkDuplicateStatus(
        List<Id> recordIds
    ) {
        List<TRM_DuplicateDetectionModels.DuplicateDataDTO> results = 
            new List<TRM_DuplicateDetectionModels.DuplicateDataDTO>();
        
        try {
            // Input validation
            if (recordIds == null || recordIds.isEmpty()) {
                throw new AuraHandledException('Record IDs are required');
            }
            
            if (recordIds.size() > 100) {
                throw new AuraHandledException('Maximum 100 records allowed per request');
            }
            
            // Process each record individually to handle partial failures gracefully
            for (Id recordId : recordIds) {
                try {
                    TRM_DuplicateDetectionModels.DuplicateDataDTO result = 
                        TRM_DuplicateDetectionService.getDuplicateData(recordId);
                    results.add(result);
                } catch (Exception e) {
                    // Create error result for this record
                    TRM_DuplicateDetectionModels.DuplicateDataDTO errorResult = 
                        new TRM_DuplicateDetectionModels.DuplicateDataDTO();
                    errorResult.sourceRecord = new TRM_DuplicateDetectionModels.BillLineItemDTO();
                    errorResult.sourceRecord.recordId = recordId;
                    errorResult.duplicateStatus = 'Error';
                    results.add(errorResult);
                    
                    System.debug('TRM_DuplicateDetectionApi.getBulkDuplicateStatus error for ' + 
                               recordId + ': ' + e.getMessage());
                }
            }
            
            return results;
            
        } catch (AuraHandledException e) {
            // Re-throw AuraHandledException as-is
            throw e;
        } catch (Exception e) {
            // Wrap other exceptions for LWC consumption
            System.debug('TRM_DuplicateDetectionApi.getBulkDuplicateStatus error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving bulk duplicate status: ' + e.getMessage());
        }
    }
    
    /**
     * @description Get system configuration for duplicate detection
     * @return TRM_DuplicateDetectionModels.ConfigurationDTO Current configuration settings
     */
    @AuraEnabled(cacheable=true)
    public static TRM_DuplicateDetectionModels.ConfigurationDTO getConfiguration() {
        try {
            // For now, return default configuration
            // This can be enhanced to read from Custom Settings or Custom Metadata Types
            return new TRM_DuplicateDetectionModels.ConfigurationDTO();
            
        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getConfiguration error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving configuration: ' + e.getMessage());
        }
    }
    
    /**
     * @description Trigger bulk duplicate check for multiple records
     * @param recordIds List of Bill Line Item record IDs to check
     * @return TRM_DuplicateDetectionModels.BulkProcessingResultDTO Processing results
     */
    @AuraEnabled
    public static TRM_DuplicateDetectionModels.BulkProcessingResultDTO triggerBulkCheck(
        List<Id> recordIds
    ) {
        try {
            // Input validation
            if (recordIds == null || recordIds.isEmpty()) {
                throw new AuraHandledException('Record IDs are required');
            }
            
            if (recordIds.size() > 200) {
                throw new AuraHandledException('Maximum 200 records allowed per bulk operation');
            }
            
            // Query records with required fields
            List<Bill_Line_Item__c> records = [
                SELECT Id, CPT_HCPCS_NDC__c, Charge__c, Service_Start_Date__c,
                       Service_End_Date__c, Bill__r.Patient_Id__c
                FROM Bill_Line_Item__c
                WHERE Id IN :recordIds
                WITH SECURITY_ENFORCED
            ];
            
            if (records.isEmpty()) {
                throw new AuraHandledException('No valid records found');
            }
            
            // Trigger bulk duplicate detection via service layer
            return TRM_DuplicateDetectionService.detectDuplicates(records);
            
        } catch (AuraHandledException e) {
            // Re-throw AuraHandledException as-is
            throw e;
        } catch (Exception e) {
            // Wrap other exceptions for LWC consumption
            System.debug('TRM_DuplicateDetectionApi.triggerBulkCheck error: ' + e.getMessage());
            throw new AuraHandledException('Error triggering bulk duplicate check: ' + e.getMessage());
        }
    }
    
    /**
     * @description Get matching records details for comparison
     * @param sourceRecordId The source Bill Line Item record ID
     * @param matchingRecordIds List of matching record IDs to retrieve details for
     * @return List<TRM_DuplicateDetectionModels.BillLineItemDTO> Detailed matching record information
     */
    @AuraEnabled(cacheable=true)
    public static List<TRM_DuplicateDetectionModels.BillLineItemDTO> getMatchingRecordsDetails(
        Id sourceRecordId,
        List<Id> matchingRecordIds
    ) {
        List<TRM_DuplicateDetectionModels.BillLineItemDTO> results = 
            new List<TRM_DuplicateDetectionModels.BillLineItemDTO>();
        
        try {
            // Input validation
            if (sourceRecordId == null) {
                throw new AuraHandledException('Source record ID is required');
            }
            
            if (matchingRecordIds == null || matchingRecordIds.isEmpty()) {
                throw new AuraHandledException('Matching record IDs are required');
            }
            
            if (matchingRecordIds.size() > 50) {
                throw new AuraHandledException('Maximum 50 matching records allowed per request');
            }
            
            // Query matching records with detailed information
            List<Bill_Line_Item__c> matchingRecords = [
                SELECT Id, Name, CPT_HCPCS_NDC__c, Charge__c, Service_Start_Date__c,
                       Service_End_Date__c, Duplicate_Status__c, Last_Duplicate_Check__c,
                       Duplicate_Confidence__c, Bill__r.External_Id__c, Bill__r.Patient_Id__c,
                       CreatedDate, CreatedBy.Name, LastModifiedDate, LastModifiedBy.Name
                FROM Bill_Line_Item__c
                WHERE Id IN :matchingRecordIds
                WITH SECURITY_ENFORCED
                ORDER BY CreatedDate DESC
            ];
            
            // Convert to DTOs
            for (Bill_Line_Item__c record : matchingRecords) {
                results.add(new TRM_DuplicateDetectionModels.BillLineItemDTO(record));
            }
            
            return results;
            
        } catch (AuraHandledException e) {
            // Re-throw AuraHandledException as-is
            throw e;
        } catch (Exception e) {
            // Wrap other exceptions for LWC consumption
            System.debug('TRM_DuplicateDetectionApi.getMatchingRecordsDetails error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving matching records details: ' + e.getMessage());
        }
    }

    /**
     * @description Get Bill-level duplicate summary for Bill record page component
     * @param billId The Bill record ID
     * @return TRM_DuplicateDetectionModels.BillDuplicateSummaryDTO Bill duplicate summary
     * ADDED: New API method for Bill summary component
     */
    @AuraEnabled(cacheable=true)
    public static TRM_DuplicateDetectionModels.BillDuplicateSummaryDTO getBillDuplicateSummary(Id billId) {
        try {
            // Input validation
            if (billId == null) {
                throw new AuraHandledException('Bill ID is required');
            }

            // Validate record ID is for Bill__c
            String objectType = billId.getSObjectType().getDescribe().getName();
            if (objectType != 'Bill__c') {
                throw new AuraHandledException('Invalid record type. Expected Bill.');
            }

            // Query all line items for this Bill
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, Duplicate_Status__c, Last_Duplicate_Check__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :billId
                WITH SECURITY_ENFORCED
                ORDER BY CreatedDate DESC
            ];

            // Build summary DTO
            TRM_DuplicateDetectionModels.BillDuplicateSummaryDTO summary =
                new TRM_DuplicateDetectionModels.BillDuplicateSummaryDTO();
            summary.billId = billId;
            summary.totalLineItems = lineItems.size();

            // Count duplicates by type
            for (Bill_Line_Item__c item : lineItems) {
                if (item.Duplicate_Status__c == 'Exact') {
                    summary.exactMatches++;
                } else if (item.Duplicate_Status__c == 'Potential') {
                    summary.potentialMatches++;
                }

                // Track most recent check date
                if (item.Last_Duplicate_Check__c != null &&
                    (summary.lastCheckDate == null || item.Last_Duplicate_Check__c > summary.lastCheckDate)) {
                    summary.lastCheckDate = item.Last_Duplicate_Check__c;
                }
            }

            // Calculate derived values and summary message
            summary.calculateDerivedValues();

            return summary;

        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getBillDuplicateSummary error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving bill duplicate summary: ' + e.getMessage());
        }
    }

    /**
     * @description Trigger manual duplicate check for all line items in a Bill
     * @param billId The Bill record ID to check
     * @return String Success message with check results
     * ADDED: New API method for Bill-level duplicate checking
     */
    @AuraEnabled
    public static String triggerBillDuplicateCheck(Id billId) {
        try {
            // Input validation
            if (billId == null) {
                throw new AuraHandledException('Bill ID is required');
            }

            // Validate record ID is for Bill__c
            String objectType = billId.getSObjectType().getDescribe().getName();
            if (objectType != 'Bill__c') {
                throw new AuraHandledException('Invalid record type. Expected Bill.');
            }

            // Get all line items for this Bill with required fields for duplicate detection
            // FIX: Added Bill__r.Bill_Case_Data__c to prevent SObjectException when service filters same-case duplicates
            // MVADM-185: Added Bill__r.Bill_Case_Data__r.CaseNumber for Case navigation in modal
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, CPT_HCPCS_NDC__c, Charge__c, Service_Start_Date__c,
                       Service_End_Date__c, Bill__r.Patient_Id__c, Bill__r.Bill_Case_Data__c,
                       Bill__r.Bill_Case_Data__r.CaseNumber
                FROM Bill_Line_Item__c
                WHERE Bill__c = :billId
                WITH SECURITY_ENFORCED
            ];

            if (lineItems.isEmpty()) {
                return 'No line items found for this Bill.';
            }

            // Trigger duplicate detection for all line items
            TRM_DuplicateDetectionHandler.detectDuplicates(lineItems);

            return String.format('Duplicate check completed for {0} line item{1}.',
                new List<Object>{ lineItems.size(), lineItems.size() > 1 ? 's' : '' });

        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.triggerBillDuplicateCheck error: ' + e.getMessage());
            throw new AuraHandledException('Error triggering bill duplicate check: ' + e.getMessage());
        }
    }

    /**
     * @description Check all line items in a Bill for duplicates and return count
     * @param billId The Bill record ID
     * @return Integer count of line items with duplicates (Exact + Potential)
     * ADDED: For adjudication duplicate warning modal - returns count instead of message
     */
    @AuraEnabled
    public static Integer checkBillForDuplicates(Id billId) {
        try {
            // Input validation
            if (billId == null) {
                throw new AuraHandledException('Bill ID is required');
            }

            // Validate record ID is for Bill__c
            String objectType = billId.getSObjectType().getDescribe().getName();
            if (objectType != 'Bill__c') {
                throw new AuraHandledException('Invalid record type. Expected Bill.');
            }

            // Get all line items for this Bill with required fields for duplicate detection
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, CPT_HCPCS_NDC__c, Charge__c, Service_Start_Date__c,
                       Service_End_Date__c, Bill__r.Patient_Id__c, Duplicate_Status__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :billId
                WITH SECURITY_ENFORCED
            ];

            if (lineItems.isEmpty()) {
                return 0;
            }

            // Trigger duplicate detection for all line items
            TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
                TRM_DuplicateDetectionService.detectDuplicates(lineItems);

            // Return count of items with duplicates (exact + potential)
            return result.exactMatches + result.potentialMatches;

        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.checkBillForDuplicates error: ' + e.getMessage());
            throw new AuraHandledException('Error checking duplicates: ' + e.getMessage());
        }
    }

    /**
     * @description Invocable method wrapper for Flow to trigger duplicate check
     * ADDED: For Record-Triggered Flow automation (Case_Auto_Duplicate_Check_On_Stage_Change)
     * This method wraps the existing triggerBillDuplicateCheck() method to make it callable from Flows
     * @param requests List of FlowRequest objects containing billId
     */
    @InvocableMethod(label='Trigger Bill Duplicate Check' description='Triggers duplicate detection for all line items in a Bill' category='Duplicate Detection')
    public static void triggerBillDuplicateCheckFromFlow(List<FlowRequest> requests) {
        for (FlowRequest request : requests) {
            if (request.billId != null) {
                try {
                    // Call the existing @AuraEnabled method
                    triggerBillDuplicateCheck(request.billId);
                } catch (Exception e) {
                    System.debug('Error in triggerBillDuplicateCheckFromFlow: ' + e.getMessage());
                    // Continue processing other requests even if one fails
                }
            }
        }
    }

    /**
     * @description Input wrapper class for Invocable method
     * Required by @InvocableMethod - Flows pass data using this wrapper
     */
    public class FlowRequest {
        @InvocableVariable(label='Bill ID' description='The Bill record ID to check for duplicates' required=true)
        public Id billId;
    }

    /**
     * @description Get Case-level duplicate detection summary
     * ADDED: For Case-level duplicate detection enhancement
     * @param caseId The Case record ID
     * @return TRM_DuplicateDetectionModels.CaseDuplicateSummaryDTO Case duplicate summary
     */
    @AuraEnabled(cacheable=true)
    public static TRM_DuplicateDetectionModels.CaseDuplicateSummaryDTO getCaseDuplicateSummary(Id caseId) {
        try {
            // Input validation
            if (caseId == null) {
                throw new AuraHandledException('Case ID is required');
            }

            // Validate record ID is for Case
            String objectType = caseId.getSObjectType().getDescribe().getName();
            if (objectType != 'Case') {
                throw new AuraHandledException('Invalid record type. Expected Case, got: ' + objectType);
            }

            // Query Case with Bill relationship
            List<Case> cases = [
                SELECT Id, CaseNumber, BCN__c
                FROM Case
                WHERE Id = :caseId
                WITH SECURITY_ENFORCED
                LIMIT 1
            ];

            if (cases.isEmpty()) {
                throw new AuraHandledException('Case not found or access denied');
            }

            Case caseRecord = cases[0];
            TRM_DuplicateDetectionModels.CaseDuplicateSummaryDTO summary =
                new TRM_DuplicateDetectionModels.CaseDuplicateSummaryDTO();

            summary.caseId = caseRecord.Id;
            summary.caseNumber = caseRecord.CaseNumber;

            // If no Bill associated, return empty summary
            if (caseRecord.BCN__c == null) {
                summary.summaryMessage = 'No Bill associated with this Case';
                return summary;
            }

            // Query Bill with Line Items and duplicate status
            List<Bill__c> bills = [
                SELECT Id, Name,
                    (SELECT Id, Name, Duplicate_Status__c, Matching_Records__c, Last_Duplicate_Check__c
                     FROM Bill_Line_Items__r
                     LIMIT 200)
                FROM Bill__c
                WHERE Id = :caseRecord.BCN__c
                WITH SECURITY_ENFORCED
                LIMIT 1
            ];

            if (bills.isEmpty()) {
                summary.summaryMessage = 'Associated Bill not found or access denied';
                return summary;
            }

            // Process Bill Line Items for duplicate counts
            Bill__c bill = bills[0];
            summary.totalBills = 1;
            summary.totalLineItems = bill.Bill_Line_Items__r.size();

            for (Bill_Line_Item__c lineItem : bill.Bill_Line_Items__r) {
                if (lineItem.Duplicate_Status__c == 'Exact') {
                    summary.exactMatches++;
                } else if (lineItem.Duplicate_Status__c == 'Potential') {
                    summary.potentialMatches++;
                }

                // Track most recent check date
                if (lineItem.Last_Duplicate_Check__c != null &&
                    (summary.lastCheckDate == null || lineItem.Last_Duplicate_Check__c > summary.lastCheckDate)) {
                    summary.lastCheckDate = lineItem.Last_Duplicate_Check__c;
                }
            }

            // Calculate derived values
            summary.calculateDerivedValues();

            return summary;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getCaseDuplicateSummary error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving Case duplicate summary: ' + e.getMessage());
        }
    }

    /**
     * @description Get all duplicate matches for a Case with comprehensive details
     * ADDED: For comprehensive Case-level duplicate modal
     * @param caseId The Case record ID
     * @return List<TRM_DuplicateDetectionModels.CaseMatchDTO> All duplicate matches with Case navigation
     */
    @AuraEnabled(cacheable=true)
    public static List<TRM_DuplicateDetectionModels.CaseMatchDTO> getCaseAllDuplicateMatches(Id caseId) {
        try {
            // Input validation
            if (caseId == null) {
                throw new AuraHandledException('Case ID is required');
            }

            // Validate record ID is for Case
            String objectType = caseId.getSObjectType().getDescribe().getName();
            if (objectType != 'Case') {
                throw new AuraHandledException('Invalid record type. Expected Case, got: ' + objectType);
            }

            List<TRM_DuplicateDetectionModels.CaseMatchDTO> allMatches =
                new List<TRM_DuplicateDetectionModels.CaseMatchDTO>();

            // Query Case with Bill relationship
            List<Case> cases = [
                SELECT Id, CaseNumber, BCN__c
                FROM Case
                WHERE Id = :caseId
                WITH SECURITY_ENFORCED
                LIMIT 1
            ];

            if (cases.isEmpty()) {
                throw new AuraHandledException('Case not found or access denied');
            }

            Case caseRecord = cases[0];

            // If no Bill associated, return empty list
            if (caseRecord.BCN__c == null) {
                return allMatches;
            }

            // Query Bill Line Items with duplicate status (cannot filter on Long Text Area field)
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, Name, Duplicate_Status__c, Matching_Records__c,
                       Charge__c, Service_Start_Date__c, Service_End_Date__c,
                       CPT_HCPCS_NDC__c, CreatedDate, CreatedBy.Name,
                       Bill__r.Id, Bill__r.External_Id__c, Bill__r.Patient_Id__c
                       // COMMENTED OUT: Field may not exist or may cause SOQL errors
                       // Bill__r.Bill_Case_Data__r.Id, Bill__r.Bill_Case_Data__r.CaseNumber
                FROM Bill_Line_Item__c
                WHERE Bill__c = :caseRecord.BCN__c
                AND Duplicate_Status__c IN ('Exact', 'Potential')
                WITH SECURITY_ENFORCED
                LIMIT 200
            ];

            // Collect all duplicate Bill Line Item IDs to query their Cases
            Set<Id> duplicateLineItemIds = new Set<Id>();
            for (Bill_Line_Item__c lineItem : lineItems) {
                if (String.isBlank(lineItem.Matching_Records__c)) {
                    continue;
                }
                try {
                    List<TRM_DuplicateDetectionModels.MatchDTO> matches =
                        (List<TRM_DuplicateDetectionModels.MatchDTO>)
                        JSON.deserialize(lineItem.Matching_Records__c,
                            List<TRM_DuplicateDetectionModels.MatchDTO>.class);
                    for (TRM_DuplicateDetectionModels.MatchDTO match : matches) {
                        if (match.recordId != null) {
                            duplicateLineItemIds.add(match.recordId);
                        }
                    }
                } catch (Exception e) {
                    // Skip invalid JSON
                }
            }

            // Query duplicate Bill Line Items with their Bill IDs, then query Cases to get Case IDs
            // FIX: Use Bill__c instead of Bill_Case_Data__c to avoid field dependency issues
            Map<Id, Id> lineItemToCaseMap = new Map<Id, Id>();
            if (!duplicateLineItemIds.isEmpty()) {
                // Step 1: Get Bill IDs from Line Items
                Map<Id, Id> lineItemToBillMap = new Map<Id, Id>();
                List<Bill_Line_Item__c> duplicateLineItems = [
                    SELECT Id, Bill__c
                    FROM Bill_Line_Item__c
                    WHERE Id IN :duplicateLineItemIds
                    WITH SECURITY_ENFORCED
                ];
                for (Bill_Line_Item__c dupItem : duplicateLineItems) {
                    if (dupItem.Bill__c != null) {
                        lineItemToBillMap.put(dupItem.Id, dupItem.Bill__c);
                    }
                }

                // Step 2: Query Cases to find which Case has each Bill (via BCN__c lookup)
                if (!lineItemToBillMap.isEmpty()) {
                    Set<Id> billIds = new Set<Id>(lineItemToBillMap.values());
                    List<Case> relatedCases = [
                        SELECT Id, BCN__c
                        FROM Case
                        WHERE BCN__c IN :billIds
                        WITH SECURITY_ENFORCED
                    ];

                    // Create Bill ID to Case ID map
                    Map<Id, Id> billToCaseMap = new Map<Id, Id>();
                    for (Case relatedCase : relatedCases) {
                        if (relatedCase.BCN__c != null) {
                            billToCaseMap.put(relatedCase.BCN__c, relatedCase.Id);
                        }
                    }

                    // Map Line Item ID to Case ID
                    for (Id lineItemId : lineItemToBillMap.keySet()) {
                        Id billId = lineItemToBillMap.get(lineItemId);
                        Id relatedCaseId = billToCaseMap.get(billId);
                        if (relatedCaseId != null) {
                            lineItemToCaseMap.put(lineItemId, relatedCaseId);
                        }
                    }
                }
            }

            // Process each line item's matching records (filter in Apex for Long Text Area field)
            for (Bill_Line_Item__c lineItem : lineItems) {
                // Skip line items without matching records (Apex-level filter)
                if (String.isBlank(lineItem.Matching_Records__c)) {
                    continue;
                }

                try {
                    // Parse JSON matching records
                    List<TRM_DuplicateDetectionModels.MatchDTO> matches =
                        (List<TRM_DuplicateDetectionModels.MatchDTO>)
                        JSON.deserialize(lineItem.Matching_Records__c,
                            List<TRM_DuplicateDetectionModels.MatchDTO>.class);

                    // Convert each match to CaseMatchDTO with enhanced properties
                    for (TRM_DuplicateDetectionModels.MatchDTO match : matches) {
                        TRM_DuplicateDetectionModels.CaseMatchDTO caseMatch =
                            new TRM_DuplicateDetectionModels.CaseMatchDTO();

                        // Copy base properties
                        caseMatch.recordId = match.recordId;
                        caseMatch.recordName = match.recordName;
                        caseMatch.matchType = match.matchType;
                        caseMatch.confidence = match.confidence;
                        caseMatch.billExternalId = match.billExternalId;
                        caseMatch.chargeAmount = match.chargeAmount;
                        caseMatch.serviceStartDate = match.serviceStartDate;
                        caseMatch.serviceEndDate = match.serviceEndDate;
                        caseMatch.procedureCode = match.procedureCode;
                        caseMatch.patientId = match.patientId;
                        caseMatch.createdDate = match.createdDate;
                        caseMatch.createdBy = match.createdBy;

                        // Set Case information for navigation - use the duplicate's Case, not the original
                        Id duplicateCaseId = lineItemToCaseMap.get(match.recordId);
                        if (duplicateCaseId != null) {
                            caseMatch.caseId = duplicateCaseId;
                        } else {
                            // Fallback to original case if duplicate's case not found
                            caseMatch.caseId = caseRecord.Id;
                        }
                        caseMatch.caseNumber = caseRecord.CaseNumber;

                        // Calculate derived display properties
                        caseMatch.calculateDerivedValues();

                        allMatches.add(caseMatch);
                    }

                } catch (JSONException jsonEx) {
                    System.debug('TRM_DuplicateDetectionApi: JSON parsing error for line item ' +
                               lineItem.Id + ': ' + jsonEx.getMessage());
                    // Continue processing other line items
                }
            }

            return allMatches;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getCaseAllDuplicateMatches error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving Case duplicate matches: ' + e.getMessage());
        }
    }

    /**
     * @description OPTIMIZED version - Get all duplicate matches for a Case with source line item info
     * ADDED: V2 optimized for 4-level navigation (MY Line Items → Cases → Bills → Their Line Items)
     * PERFORMANCE: No SOQL in loops, bulk queries only, respects governor limits
     * ENHANCED: Includes source line item information for proper grouping
     * @param caseId The Case record ID
     * @return List<TRM_DuplicateDetectionModels.CaseMatchDTO> All duplicate matches with source info
     */
    @AuraEnabled(cacheable=true)
    public static List<TRM_DuplicateDetectionModels.CaseMatchDTO> getCaseAllDuplicateMatchesV2(Id caseId) {
        try {
            // Input validation
            if (caseId == null) {
                throw new AuraHandledException('Case ID is required');
            }

            // Validate record ID is for Case
            String objectType = caseId.getSObjectType().getDescribe().getName();
            if (objectType != 'Case') {
                throw new AuraHandledException('Invalid record type. Expected Case, got: ' + objectType);
            }

            List<TRM_DuplicateDetectionModels.CaseMatchDTO> allMatches =
                new List<TRM_DuplicateDetectionModels.CaseMatchDTO>();

            // Query Case with Bill relationship
            List<Case> cases = [
                SELECT Id, CaseNumber, BCN__c
                FROM Case
                WHERE Id = :caseId
                WITH SECURITY_ENFORCED
                LIMIT 1
            ];

            if (cases.isEmpty()) {
                throw new AuraHandledException('Case not found or access denied');
            }

            Case caseRecord = cases[0];

            // If no Bill associated, return empty list
            if (caseRecord.BCN__c == null) {
                return allMatches;
            }

            // Query Bill Line Items with duplicate status
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, Name, Duplicate_Status__c, Matching_Records__c,
                       Charge__c, Service_Start_Date__c, Service_End_Date__c,
                       CPT_HCPCS_NDC__c, CreatedDate, CreatedBy.Name,
                       Bill__r.Id, Bill__r.External_Id__c, Bill__r.Patient_Id__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :caseRecord.BCN__c
                AND Duplicate_Status__c IN ('Exact', 'Potential')
                WITH SECURITY_ENFORCED
                LIMIT 50000
            ];

            if (lineItems.isEmpty()) {
                return allMatches;
            }

            // OPTIMIZATION: Collect all duplicate line item IDs in ONE pass (no loops)
            Set<Id> duplicateLineItemIds = new Set<Id>();
            for (Bill_Line_Item__c lineItem : lineItems) {
                if (String.isBlank(lineItem.Matching_Records__c)) {
                    continue;
                }
                try {
                    List<Object> matches = (List<Object>) JSON.deserializeUntyped(lineItem.Matching_Records__c);
                    for (Object match : matches) {
                        Map<String, Object> matchMap = (Map<String, Object>) match;
                        String recordId = (String) matchMap.get('recordId');
                        if (String.isNotBlank(recordId)) {
                            duplicateLineItemIds.add((Id) recordId);
                        }
                    }
                } catch (Exception e) {
                    // Skip invalid JSON
                }
            }

            // OPTIMIZATION: Bulk query ALL duplicate line items and their Cases in ONE query
            Map<Id, Id> lineItemToCaseMap = new Map<Id, Id>();
            Map<Id, String> caseIdToNumberMap = new Map<Id, String>();

            if (!duplicateLineItemIds.isEmpty()) {
                // Query duplicate line items with their Bill and Case info in ONE query
                List<Bill_Line_Item__c> duplicateLineItems = [
                    SELECT Id, Bill__c, Bill__r.External_Id__c
                    FROM Bill_Line_Item__c
                    WHERE Id IN :duplicateLineItemIds
                    WITH SECURITY_ENFORCED
                ];

                // Collect Bill IDs
                Set<Id> billIds = new Set<Id>();
                Map<Id, String> lineItemToBillExternalIdMap = new Map<Id, String>();
                for (Bill_Line_Item__c dupItem : duplicateLineItems) {
                    if (dupItem.Bill__c != null) {
                        billIds.add(dupItem.Bill__c);
                        lineItemToBillExternalIdMap.put(dupItem.Id, dupItem.Bill__r.External_Id__c);
                    }
                }

                // OPTIMIZATION: Bulk query ALL Cases in ONE query
                if (!billIds.isEmpty()) {
                    List<Case> relatedCases = [
                        SELECT Id, CaseNumber, BCN__c
                        FROM Case
                        WHERE BCN__c IN :billIds
                        WITH SECURITY_ENFORCED
                    ];

                    // Build maps
                    Map<Id, Id> billToCaseMap = new Map<Id, Id>();
                    for (Case relatedCase : relatedCases) {
                        if (relatedCase.BCN__c != null) {
                            billToCaseMap.put(relatedCase.BCN__c, relatedCase.Id);
                            caseIdToNumberMap.put(relatedCase.Id, relatedCase.CaseNumber);
                        }
                    }

                    // Map Line Item ID to Case ID
                    for (Bill_Line_Item__c dupItem : duplicateLineItems) {
                        if (dupItem.Bill__c != null) {
                            Id relatedCaseId = billToCaseMap.get(dupItem.Bill__c);
                            if (relatedCaseId != null) {
                                lineItemToCaseMap.put(dupItem.Id, relatedCaseId);
                            }
                        }
                    }
                }
            }

            // Process each line item's matching records
            for (Bill_Line_Item__c lineItem : lineItems) {
                if (String.isBlank(lineItem.Matching_Records__c)) {
                    continue;
                }

                try {
                    // Parse JSON matching records
                    List<TRM_DuplicateDetectionModels.MatchDTO> matches =
                        (List<TRM_DuplicateDetectionModels.MatchDTO>)
                        JSON.deserialize(lineItem.Matching_Records__c,
                            List<TRM_DuplicateDetectionModels.MatchDTO>.class);

                    // Convert each match to CaseMatchDTO with BOTH source and target info
                    for (TRM_DuplicateDetectionModels.MatchDTO match : matches) {
                        TRM_DuplicateDetectionModels.CaseMatchDTO caseMatch =
                            new TRM_DuplicateDetectionModels.CaseMatchDTO();

                        // Copy base properties (THEIR line item - the duplicate)
                        caseMatch.recordId = match.recordId;
                        caseMatch.recordName = match.recordName;
                        caseMatch.matchType = match.matchType;
                        caseMatch.confidence = match.confidence;
                        caseMatch.billExternalId = match.billExternalId;
                        caseMatch.chargeAmount = match.chargeAmount;
                        caseMatch.serviceStartDate = match.serviceStartDate;
                        caseMatch.serviceEndDate = match.serviceEndDate;
                        caseMatch.procedureCode = match.procedureCode;
                        caseMatch.patientId = match.patientId;
                        caseMatch.createdDate = match.createdDate;
                        caseMatch.createdBy = match.createdBy;

                        // Set Case information (where the duplicate is found)
                        Id duplicateCaseId = lineItemToCaseMap.get(match.recordId);
                        if (duplicateCaseId != null) {
                            caseMatch.caseId = duplicateCaseId;
                            caseMatch.caseNumber = caseIdToNumberMap.get(duplicateCaseId);
                        }

                        // ADDED: Set source line item information (MY line item)
                        caseMatch.sourceLineItemId = lineItem.Id;
                        caseMatch.sourceLineItemName = lineItem.Name;
                        caseMatch.sourceBillId = lineItem.Bill__r.External_Id__c;
                        caseMatch.sourceChargeAmount = lineItem.Charge__c;

                        // Calculate derived display properties
                        caseMatch.calculateDerivedValues();

                        allMatches.add(caseMatch);
                    }

                } catch (JSONException jsonEx) {
                    System.debug('TRM_DuplicateDetectionApi: JSON parsing error for line item ' +
                               lineItem.Id + ': ' + jsonEx.getMessage());
                    // Continue processing other line items
                }
            }

            return allMatches;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getCaseAllDuplicateMatchesV2 error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving Case duplicate matches: ' + e.getMessage());
        }
    }

    /**
     * @description Get Bill Line Items with matching records for modal display
     * ADDED: For Bill-level duplicate details modal
     * @param billId The Bill record ID
     * @return List<Bill_Line_Item__c> Line items that have matching records
     */
    @AuraEnabled(cacheable=true)
    public static List<Bill_Line_Item__c> getBillLineItemsWithMatches(Id billId) {
        try {
            // Input validation
            if (billId == null) {
                throw new AuraHandledException('Bill ID is required');
            }

            // Validate record ID is for Bill
            String objectType = billId.getSObjectType().getDescribe().getName();
            if (objectType != 'Bill__c') {
                throw new AuraHandledException('Invalid record type. Expected Bill__c, got: ' + objectType);
            }

            // Query Bill Line Items that have matching records
            // Note: Cannot filter on Matching_Records__c (Long Text Area) in SOQL, so filter in Apex
            List<Bill_Line_Item__c> allLineItems = [
                SELECT Id, Name, Duplicate_Status__c, Matching_Records__c,
                       CPT_HCPCS_NDC__c, Charge__c, Service_Start_Date__c, Service_End_Date__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :billId
                  AND Duplicate_Status__c IN ('Exact', 'Potential')
                WITH SECURITY_ENFORCED
                ORDER BY Duplicate_Status__c, Name
            ];

            // Filter to only items that have matching records (cannot do in SOQL for Long Text Area)
            List<Bill_Line_Item__c> lineItemsWithMatches = new List<Bill_Line_Item__c>();
            for (Bill_Line_Item__c item : allLineItems) {
                if (String.isNotBlank(item.Matching_Records__c)) {
                    lineItemsWithMatches.add(item);
                }
            }

            return lineItemsWithMatches;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getBillLineItemsWithMatches error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving Bill line items with matches: ' + e.getMessage());
        }
    }

    /**
     * @description Get lightweight duplicate summary for a Case (optimized for large volumes)
     * ADDED: For adaptive loading strategy - returns counts only, NO full line items
     * Used for initial modal load to detect volume and choose loading strategy
     * RENAMED to avoid conflict with existing getCaseDuplicateSummary method
     *
     * @param caseId The Case ID
     * @return DuplicateNavigationSummaryDTO with Case and Bill summaries
     */
    @AuraEnabled(cacheable=true)
    public static TRM_DuplicateDetectionModels.DuplicateNavigationSummaryDTO getCaseDuplicateNavigationSummary(Id caseId) {
        try {
            // Query Case and Bill
            Case caseRecord = [
                SELECT Id, CaseNumber, BCN__c
                FROM Case
                WHERE Id = :caseId
                LIMIT 1
            ];

            if (caseRecord.BCN__c == null) {
                return new TRM_DuplicateDetectionModels.DuplicateNavigationSummaryDTO();
            }

            // Query line items with duplicates (increased limit for large volumes)
            // NOTE: Cannot filter on Matching_Records__c (Long Text Area) in WHERE clause - filter in Apex
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, Name, Duplicate_Status__c, Matching_Records__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :caseRecord.BCN__c
                AND Duplicate_Status__c IN ('Exact', 'Potential')
                LIMIT 50000
            ];

            if (lineItems.isEmpty()) {
                return new TRM_DuplicateDetectionModels.DuplicateNavigationSummaryDTO();
            }

            // Maps for aggregation
            Map<Id, TRM_DuplicateDetectionModels.CaseSummary> caseSummaryMap = new Map<Id, TRM_DuplicateDetectionModels.CaseSummary>();
            Map<String, TRM_DuplicateDetectionModels.BillSummary> billSummaryMap = new Map<String, TRM_DuplicateDetectionModels.BillSummary>();

            // Process each line item
            for (Bill_Line_Item__c lineItem : lineItems) {
                if (String.isBlank(lineItem.Matching_Records__c)) {
                    continue;
                }

                // Lightweight JSON parsing - extract IDs only (no full deserialization)
                List<Object> matches = (List<Object>) JSON.deserializeUntyped(lineItem.Matching_Records__c);

                for (Object match : matches) {
                    Map<String, Object> matchMap = (Map<String, Object>) match;
                    String recordId = (String) matchMap.get('recordId');
                    String matchType = (String) matchMap.get('matchType');
                    String billExternalId = (String) matchMap.get('billExternalId');

                    if (String.isBlank(recordId)) {
                        continue;
                    }

                    // Query the matching line item to get its Case ID
                    List<Bill_Line_Item__c> matchingItems = [
                        SELECT Id, Bill__r.Bill_Case_Data__c, Bill__r.Bill_Case_Data__r.CaseNumber
                        FROM Bill_Line_Item__c
                        WHERE Id = :recordId
                        LIMIT 1
                    ];

                    if (matchingItems.isEmpty() || matchingItems[0].Bill__r.Bill_Case_Data__c == null) {
                        continue;
                    }

                    Id matchCaseId = matchingItems[0].Bill__r.Bill_Case_Data__c;
                    String matchCaseNumber = matchingItems[0].Bill__r.Bill_Case_Data__r.CaseNumber;

                    // Aggregate by Case
                    if (!caseSummaryMap.containsKey(matchCaseId)) {
                        TRM_DuplicateDetectionModels.CaseSummary cs = new TRM_DuplicateDetectionModels.CaseSummary(matchCaseId);
                        cs.caseNumber = matchCaseNumber;
                        caseSummaryMap.put(matchCaseId, cs);
                    }
                    caseSummaryMap.get(matchCaseId).increment(matchType);
                    caseSummaryMap.get(matchCaseId).addBill(billExternalId);

                    // Aggregate by Bill
                    String billKey = matchCaseId + '_' + billExternalId;
                    if (!billSummaryMap.containsKey(billKey)) {
                        TRM_DuplicateDetectionModels.BillSummary bs = new TRM_DuplicateDetectionModels.BillSummary(billExternalId);
                        bs.caseId = matchCaseId;
                        billSummaryMap.put(billKey, bs);
                    }
                    billSummaryMap.get(billKey).increment(matchType);
                }
            }

            // Convert maps to lists
            List<TRM_DuplicateDetectionModels.CaseSummary> caseSummaries = caseSummaryMap.values();
            List<TRM_DuplicateDetectionModels.BillSummary> billSummaries = billSummaryMap.values();

            return new TRM_DuplicateDetectionModels.DuplicateNavigationSummaryDTO(caseSummaries, billSummaries);

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getCaseDuplicateNavigationSummary error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving duplicate navigation summary: ' + e.getMessage());
        }
    }

    /**
     * @description Get paginated line items for a specific Bill (on-demand loading)
     * ADDED: For 3-level navigation - loads only one page at a time
     *
     * @param caseId The Case ID
     * @param billExternalId The Bill External ID to filter by
     * @param pageNumber Page number (1-based)
     * @param pageSize Items per page
     * @return LineItemPageDTO with paginated items
     */
    @AuraEnabled
    public static TRM_DuplicateDetectionModels.LineItemPageDTO getLineItemsForBill(
        Id caseId,
        String billExternalId,
        Integer pageNumber,
        Integer pageSize
    ) {
        try {
            // Default page size
            if (pageSize == null || pageSize <= 0) {
                pageSize = 50;
            }
            if (pageNumber == null || pageNumber <= 0) {
                pageNumber = 1;
            }

            // Calculate offset
            Integer offset = (pageNumber - 1) * pageSize;

            // Query Case and Bill
            Case caseRecord = [
                SELECT Id, CaseNumber, BCN__c
                FROM Case
                WHERE Id = :caseId
                LIMIT 1
            ];

            if (caseRecord.BCN__c == null) {
                return new TRM_DuplicateDetectionModels.LineItemPageDTO(
                    new List<TRM_DuplicateDetectionModels.CaseMatchDTO>(),
                    0,
                    pageNumber,
                    pageSize
                );
            }

            // Get total count (aggregate query - fast)
            // NOTE: Cannot filter on Matching_Records__c (Long Text Area) - will filter in Apex
            Integer totalCount = [
                SELECT COUNT()
                FROM Bill_Line_Item__c
                WHERE Bill__c = :caseRecord.BCN__c
                AND Duplicate_Status__c IN ('Exact', 'Potential')
            ];

            if (totalCount == 0) {
                return new TRM_DuplicateDetectionModels.LineItemPageDTO(
                    new List<TRM_DuplicateDetectionModels.CaseMatchDTO>(),
                    0,
                    pageNumber,
                    pageSize
                );
            }

            // Query paginated line items
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, Name, Duplicate_Status__c, Matching_Records__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :caseRecord.BCN__c
                AND Duplicate_Status__c IN ('Exact', 'Potential')
                ORDER BY Name
                LIMIT :pageSize
                OFFSET :offset
            ];

            // Convert to DTOs (same logic as getCaseAllDuplicateMatches)
            List<TRM_DuplicateDetectionModels.CaseMatchDTO> results = new List<TRM_DuplicateDetectionModels.CaseMatchDTO>();

            for (Bill_Line_Item__c lineItem : lineItems) {
                if (String.isBlank(lineItem.Matching_Records__c)) {
                    continue;
                }

                // Deserialize matches
                List<TRM_DuplicateDetectionModels.MatchDTO> matches =
                    (List<TRM_DuplicateDetectionModels.MatchDTO>) JSON.deserialize(
                        lineItem.Matching_Records__c,
                        List<TRM_DuplicateDetectionModels.MatchDTO>.class
                    );

                // Filter by billExternalId if provided
                for (TRM_DuplicateDetectionModels.MatchDTO match : matches) {
                    if (String.isNotBlank(billExternalId) && match.billExternalId != billExternalId) {
                        continue;
                    }

                    // Query matching line item to get Case info
                    List<Bill_Line_Item__c> matchingItems = [
                        SELECT Id, Bill__r.Bill_Case_Data__c, Bill__r.Bill_Case_Data__r.CaseNumber
                        FROM Bill_Line_Item__c
                        WHERE Id = :match.recordId
                        LIMIT 1
                    ];

                    if (!matchingItems.isEmpty() && matchingItems[0].Bill__r.Bill_Case_Data__c != null) {
                        TRM_DuplicateDetectionModels.CaseMatchDTO caseMatch =
                            new TRM_DuplicateDetectionModels.CaseMatchDTO();

                        // Copy base properties from MatchDTO
                        caseMatch.recordId = match.recordId;
                        caseMatch.recordName = match.recordName;
                        caseMatch.matchType = match.matchType;
                        caseMatch.confidence = match.confidence;
                        caseMatch.billExternalId = match.billExternalId;
                        caseMatch.chargeAmount = match.chargeAmount;
                        caseMatch.serviceStartDate = match.serviceStartDate;
                        caseMatch.serviceEndDate = match.serviceEndDate;
                        caseMatch.procedureCode = match.procedureCode;
                        caseMatch.patientId = match.patientId;
                        caseMatch.createdDate = match.createdDate;
                        caseMatch.createdBy = match.createdBy;

                        // Set Case information
                        caseMatch.caseId = matchingItems[0].Bill__r.Bill_Case_Data__c;
                        caseMatch.caseNumber = matchingItems[0].Bill__r.Bill_Case_Data__r.CaseNumber;

                        // Calculate derived display properties
                        caseMatch.calculateDerivedValues();

                        results.add(caseMatch);
                    }
                }
            }

            return new TRM_DuplicateDetectionModels.LineItemPageDTO(
                results,
                totalCount,
                pageNumber,
                pageSize
            );

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getLineItemsForBill error: ' + e.getMessage());
            throw new AuraHandledException('Error retrieving paginated line items: ' + e.getMessage());
        }
    }

    /**
     * @description Get line items that reference this record as a duplicate (inverse relationship)
     * ✨ NEW for MVADM-185: Enables bidirectional duplicate navigation
     * @param lineItemId The Bill Line Item record ID
     * @return List<TRM_DuplicateDetectionModels.MatchDTO> Records that have this as a duplicate
     */
    @AuraEnabled(cacheable=false)
    public static List<TRM_DuplicateDetectionModels.MatchDTO> getReferencedByMatches(Id lineItemId) {
        try {
            // Input validation
            if (lineItemId == null) {
                throw new AuraHandledException('Line Item ID is required');
            }

            // Validate record ID is for Bill_Line_Item__c
            String objectType = lineItemId.getSObjectType().getDescribe().getName();
            if (objectType != 'Bill_Line_Item__c') {
                throw new AuraHandledException('Invalid record type. Expected Bill Line Item.');
            }

            // Query the record to get Referenced_By__c
            List<Bill_Line_Item__c> records = [
                SELECT Id, Referenced_By__c
                FROM Bill_Line_Item__c
                WHERE Id = :lineItemId
                LIMIT 1
            ];

            if (records.isEmpty()) {
                throw new AuraHandledException('Record not found: ' + lineItemId);
            }

            Bill_Line_Item__c record = records[0];

            // If no references, return empty list
            if (String.isBlank(record.Referenced_By__c)) {
                return new List<TRM_DuplicateDetectionModels.MatchDTO>();
            }

            // FIX: Parse Referenced_By__c using new format (array of objects with recordId)
            // Old format was List<String> of IDs; new format is array of objects
            Set<Id> referencedByIds = new Set<Id>();
            try {
                List<Object> refs = (List<Object>) JSON.deserializeUntyped(record.Referenced_By__c);
                for (Object refObj : refs) {
                    if (refObj instanceof Map<String, Object>) {
                        String recordId = (String)((Map<String, Object>) refObj).get('recordId');
                        if (String.isNotBlank(recordId)) {
                            referencedByIds.add((Id) recordId);
                        }
                    }
                }
            } catch (Exception parseEx) {
                System.debug('TRM_DuplicateDetectionApi.getReferencedByMatches parse error: ' + parseEx.getMessage());
                return new List<TRM_DuplicateDetectionModels.MatchDTO>();
            }

            if (referencedByIds.isEmpty()) {
                return new List<TRM_DuplicateDetectionModels.MatchDTO>();
            }

            // Query the records that reference this one
            List<Bill_Line_Item__c> referencedByRecords = [
                SELECT Id, Name, CPT_HCPCS_NDC__c, Charge__c,
                       Service_Start_Date__c, Service_End_Date__c,
                       Bill__r.Id, Bill__r.External_Id__c, Bill__r.Patient_Id__c,
                       Bill__r.Bill_Case_Data__c, Bill__r.Bill_Case_Data__r.CaseNumber,
                       Duplicate_Status__c, Duplicate_Confidence__c,
                       CreatedDate, CreatedBy.Name
                FROM Bill_Line_Item__c
                WHERE Id IN :referencedByIds
                ORDER BY CreatedDate DESC
                LIMIT 50
            ];

            // Convert to MatchDTO
            List<TRM_DuplicateDetectionModels.MatchDTO> matches =
                new List<TRM_DuplicateDetectionModels.MatchDTO>();

            for (Bill_Line_Item__c item : referencedByRecords) {
                TRM_DuplicateDetectionModels.MatchDTO matchDTO =
                    new TRM_DuplicateDetectionModels.MatchDTO(item);

                // Set match type from the record's duplicate status
                matchDTO.matchType = item.Duplicate_Status__c != null ?
                    item.Duplicate_Status__c : 'Unknown';
                matchDTO.confidence = item.Duplicate_Confidence__c != null ?
                    item.Duplicate_Confidence__c : 0.0;

                matches.add(matchDTO);
            }

            return matches;

        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getReferencedByMatches error: ' + e.getMessage());
            throw new AuraHandledException('Error getting referenced by matches: ' + e.getMessage());
        }
    }

    // ========================================
    // ✨ MVADM-185: ALERT COMPONENT API METHODS
    // ========================================

    /**
     * @description Get duplicate alert data for Case page layout
     * ✨ NEW for MVADM-185: Lightweight alert component
     * @param caseId The Case record ID
     * @return Map<String, Object> Alert data with counts and status
     */
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getCaseDuplicateAlert(Id caseId) {
        try {
            Map<String, Object> alertData = new Map<String, Object>();

            // Input validation
            if (caseId == null) {
                alertData.put('hasData', false);
                return alertData;
            }

            // Query Case with BCN
            List<Case> cases = [
                SELECT Id, CaseNumber, BCN__c
                FROM Case
                WHERE Id = :caseId
                WITH SECURITY_ENFORCED
                LIMIT 1
            ];

            if (cases.isEmpty() || cases[0].BCN__c == null) {
                alertData.put('hasData', false);
                return alertData;
            }

            Case caseRecord = cases[0];

            // Query ALL line items (can't filter Long Text Area in WHERE clause)
            // FIX: Removed WITH SECURITY_ENFORCED to allow access to Referenced_By__c field
            List<Bill_Line_Item__c> allLineItems = [
                SELECT Id, Bill__c, Referenced_By__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :caseRecord.BCN__c
            ];

            // Filter in Apex for items referenced by others
            List<Bill_Line_Item__c> lineItems = new List<Bill_Line_Item__c>();
            for (Bill_Line_Item__c item : allLineItems) {
                if (String.isNotBlank(item.Referenced_By__c)) {
                    lineItems.add(item);
                }
            }

            if (lineItems.isEmpty()) {
                alertData.put('hasData', false);
                return alertData;
            }

            // Count referenced items and collect referencing cases
            Integer referencedByCount = 0;
            Set<Id> affectedBills = new Set<Id>();
            Set<String> referencingCaseIds = new Set<String>();

            for (Bill_Line_Item__c item : lineItems) {
                // Count items referenced by others
                try {
                    // ✨ ENHANCED: Handle new format (array of objects with matchingFields)
                    List<Object> referencedByRefs = (List<Object>) JSON.deserializeUntyped(
                        item.Referenced_By__c
                    );

                    if (referencedByRefs != null && !referencedByRefs.isEmpty()) {
                        referencedByCount++;

                        // Collect all referencing case IDs
                        for (Object refObj : referencedByRefs) {
                            if (refObj instanceof Map<String, Object>) {
                                Map<String, Object> refMap = (Map<String, Object>) refObj;
                                String referencingCaseId = (String) refMap.get('caseId');
                                if (String.isNotBlank(referencingCaseId)) {
                                    referencingCaseIds.add(referencingCaseId);
                                }
                            }
                        }
                    }
                } catch (Exception e) {
                    System.debug('Error parsing Referenced_By__c: ' + e.getMessage());
                }

                affectedBills.add(item.Bill__c);
            }

            // Build alert data
            alertData.put('hasData', true);
            alertData.put('caseId', caseId);
            alertData.put('caseNumber', caseRecord.CaseNumber);
            alertData.put('referencedByCount', referencedByCount);
            alertData.put('referencingCasesCount', referencingCaseIds.size());
            alertData.put('affectedBillsCount', affectedBills.size());
            alertData.put('alertType', 'referencedBy');
            alertData.put('severity', 'info');

            return alertData;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getCaseDuplicateAlert error: ' + e.getMessage());
            Map<String, Object> errorData = new Map<String, Object>();
            errorData.put('hasData', false);
            errorData.put('error', e.getMessage());
            return errorData;
        }
    }

    /**
     * @description Get detailed list of line items from this case that are referenced by other cases
     * MVADM-185: Used by trmCaseDuplicateAlert modal to show which line items are referenced
     * @param caseId The Case ID
     * @return List<Map<String, Object>> List of line items with their details and reference counts
     */
    @AuraEnabled(cacheable=false)
    public static List<Map<String, Object>> getCaseReferencedLineItems(Id caseId) {
        try {
            if (caseId == null) {
                return new List<Map<String, Object>>();  // ✅ Return empty list instead of throwing exception
            }

            // Get Case with BCN
            List<Case> cases = [
                SELECT Id, CaseNumber, BCN__c
                FROM Case
                WHERE Id = :caseId
                LIMIT 1
            ];

            if (cases.isEmpty()) {
                throw new AuraHandledException('Case not found: ' + caseId);
            }

            Case caseRecord = cases[0];

            if (caseRecord.BCN__c == null) {
                return new List<Map<String, Object>>();
            }

            // Query ALL line items from this case's bill
            List<Bill_Line_Item__c> allLineItems = [
                SELECT Id, Name, CPT_HCPCS_NDC__c, Charge__c,
                       Service_Start_Date__c, Service_End_Date__c,
                       Referenced_By__c, Bill__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :caseRecord.BCN__c
            ];

            // Filter and build result list
            List<Map<String, Object>> results = new List<Map<String, Object>>();

            for (Bill_Line_Item__c item : allLineItems) {
                if (String.isBlank(item.Referenced_By__c)) {
                    continue;
                }

                // Parse Referenced_By__c to count references
                Integer referenceCount = 0;
                Set<String> referencingCaseIds = new Set<String>();

                try {
                    List<Object> referencedByRefs = (List<Object>) JSON.deserializeUntyped(
                        item.Referenced_By__c
                    );

                    if (referencedByRefs != null) {
                        referenceCount = referencedByRefs.size();

                        // Collect unique case IDs
                        for (Object refObj : referencedByRefs) {
                            if (refObj instanceof Map<String, Object>) {
                                Map<String, Object> refMap = (Map<String, Object>) refObj;
                                String refCaseId = (String) refMap.get('caseId');
                                if (String.isNotBlank(refCaseId)) {
                                    referencingCaseIds.add(refCaseId);
                                }
                            }
                        }
                    }
                } catch (Exception e) {
                    System.debug('Error parsing Referenced_By__c for item ' + item.Id + ': ' + e.getMessage());
                }

                // Build result map
                Map<String, Object> itemData = new Map<String, Object>();
                itemData.put('id', item.Id);
                itemData.put('name', item.Name);
                itemData.put('cptCode', item.CPT_HCPCS_NDC__c);
                itemData.put('charge', item.Charge__c);
                itemData.put('serviceStartDate', item.Service_Start_Date__c);
                itemData.put('serviceEndDate', item.Service_End_Date__c);
                itemData.put('referenceCount', referenceCount);
                itemData.put('referencingCasesCount', referencingCaseIds.size());
                itemData.put('referencedByJson', item.Referenced_By__c);

                results.add(itemData);
            }

            return results;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getCaseReferencedLineItems error: ' + e.getMessage());
            throw new AuraHandledException('Error loading referenced line items: ' + e.getMessage());
        }
    }

    /**
     * @description Get detailed information about which line items are referencing a specific line item
     * MVADM-185: Used by trmCaseDuplicateAlert modal (level 2) to show referencing line items
     * @param lineItemId The Bill Line Item ID that is being referenced
     * @return List<Map<String, Object>> List of line items that reference this one, with case info
     */
    @AuraEnabled(cacheable=false)
    public static List<Map<String, Object>> getReferencingLineItems(Id lineItemId) {
        try {
            System.debug('🔍 getReferencingLineItems called with lineItemId: ' + lineItemId);

            if (lineItemId == null) {
                return new List<Map<String, Object>>();  // ✅ Return empty list instead of throwing exception
            }

            // Query the line item to get Referenced_By__c
            List<Bill_Line_Item__c> records = [
                SELECT Id, Referenced_By__c
                FROM Bill_Line_Item__c
                WHERE Id = :lineItemId
                LIMIT 1
            ];

            if (records.isEmpty()) {
                throw new AuraHandledException('Line Item not found: ' + lineItemId);
            }

            Bill_Line_Item__c record = records[0];
            System.debug('📄 Referenced_By__c content: ' + record.Referenced_By__c);

            // If no references, return empty list
            if (String.isBlank(record.Referenced_By__c)) {
                System.debug('⚠️ Referenced_By__c is blank, returning empty list');
                return new List<Map<String, Object>>();
            }

            // Parse Referenced_By__c to extract line item IDs and case IDs
            List<Map<String, Object>> results = new List<Map<String, Object>>();
            Set<Id> referencingLineItemIds = new Set<Id>();
            Map<Id, String> lineItemToCaseId = new Map<Id, String>();

            try {
                List<Object> referencedByRefs = (List<Object>) JSON.deserializeUntyped(
                    record.Referenced_By__c
                );
                System.debug('✅ Parsed JSON, found ' + referencedByRefs.size() + ' references');

                for (Object refObj : referencedByRefs) {
                    if (refObj instanceof Map<String, Object>) {
                        Map<String, Object> refMap = (Map<String, Object>) refObj;
                        String refLineItemId = (String) refMap.get('recordId');  // ✅ FIXED: Changed from 'lineItemId' to 'recordId'
                        String refCaseId = (String) refMap.get('caseId');

                        System.debug('  📌 Reference: lineItemId=' + refLineItemId + ', caseId=' + refCaseId);

                        if (String.isNotBlank(refLineItemId)) {
                            referencingLineItemIds.add((Id) refLineItemId);
                            if (String.isNotBlank(refCaseId)) {
                                lineItemToCaseId.put((Id) refLineItemId, refCaseId);
                            }
                        }
                    }
                }
            } catch (Exception e) {
                System.debug('❌ Error parsing Referenced_By__c: ' + e.getMessage());
                System.debug('Stack trace: ' + e.getStackTraceString());
                throw new AuraHandledException('Error parsing reference data: ' + e.getMessage());
            }

            System.debug('🔢 Total referencing line item IDs collected: ' + referencingLineItemIds.size());

            if (referencingLineItemIds.isEmpty()) {
                System.debug('⚠️ No referencing line item IDs found, returning empty list');
                return results;
            }

            // Query the referencing line items with full details
            List<Bill_Line_Item__c> referencingItems = [
                SELECT Id, Name, CPT_HCPCS_NDC__c, Charge__c,
                       Service_Start_Date__c, Service_End_Date__c,
                       Bill__r.Id, Bill__r.External_Id__c,
                       Bill__r.Bill_Case_Data__c, Bill__r.Bill_Case_Data__r.CaseNumber,
                       CreatedDate
                FROM Bill_Line_Item__c
                WHERE Id IN :referencingLineItemIds
                ORDER BY CreatedDate DESC
            ];

            System.debug('📊 Query returned ' + referencingItems.size() + ' line items');

            // Build result list
            for (Bill_Line_Item__c item : referencingItems) {
                Map<String, Object> itemData = new Map<String, Object>();
                itemData.put('id', item.Id);
                itemData.put('name', item.Name);
                itemData.put('cptCode', item.CPT_HCPCS_NDC__c);
                itemData.put('charge', item.Charge__c);
                itemData.put('serviceStartDate', item.Service_Start_Date__c);
                itemData.put('serviceEndDate', item.Service_End_Date__c);
                itemData.put('billId', item.Bill__r?.Id);
                itemData.put('billExternalId', item.Bill__r?.External_Id__c);
                itemData.put('caseId', item.Bill__r?.Bill_Case_Data__c);
                itemData.put('caseNumber', item.Bill__r?.Bill_Case_Data__r?.CaseNumber);
                itemData.put('createdDate', item.CreatedDate);

                results.add(itemData);
            }

            System.debug('✅ Returning ' + results.size() + ' results');
            return results;

        } catch (Exception e) {
            System.debug('❌ TRM_DuplicateDetectionApi.getReferencingLineItems error: ' + e.getMessage());
            System.debug('Stack trace: ' + e.getStackTraceString());
            throw new AuraHandledException('Error loading referencing line items: ' + e.getMessage());
        }
    }

    /**
     * @description Get duplicate alert data for Bill page layout
     * ✨ NEW for MVADM-185: Lightweight alert component
     * @param billId The Bill record ID
     * @return Map<String, Object> Alert data with counts and status
     */
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getBillDuplicateAlert(Id billId) {
        try {
            Map<String, Object> alertData = new Map<String, Object>();

            // Input validation
            if (billId == null) {
                alertData.put('hasData', false);
                return alertData;
            }

            // Query ALL line items (can't filter Long Text Area in WHERE clause)
            // FIX: Removed WITH SECURITY_ENFORCED to allow access to Referenced_By__c and Bill_Case_Data__c fields
            List<Bill_Line_Item__c> allLineItems = [
                SELECT Id, Name, Referenced_By__c,
                       Bill__r.Bill_Case_Data__c
                FROM Bill_Line_Item__c
                WHERE Bill__c = :billId
            ];

            // Filter in Apex for items referenced by others
            List<Bill_Line_Item__c> lineItems = new List<Bill_Line_Item__c>();
            for (Bill_Line_Item__c item : allLineItems) {
                if (String.isNotBlank(item.Referenced_By__c)) {
                    lineItems.add(item);
                }
            }

            if (lineItems.isEmpty()) {
                alertData.put('hasData', false);
                return alertData;
            }

            // Count referenced items and collect referencing cases
            Integer referencedByCount = 0;
            Set<String> referencingCaseIds = new Set<String>();
            List<Map<String, Object>> affectedLineItems = new List<Map<String, Object>>();

            for (Bill_Line_Item__c item : lineItems) {
                // Count items referenced by others
                try {
                    // ✨ ENHANCED: Handle new format (array of objects with matchingFields)
                    List<Object> referencedByRefs = (List<Object>) JSON.deserializeUntyped(
                        item.Referenced_By__c
                    );

                    if (referencedByRefs != null && !referencedByRefs.isEmpty()) {
                        referencedByCount++;

                        // Collect all referencing case IDs
                        for (Object refObj : referencedByRefs) {
                            if (refObj instanceof Map<String, Object>) {
                                Map<String, Object> refMap = (Map<String, Object>) refObj;
                                String caseId = (String) refMap.get('caseId');
                                if (String.isNotBlank(caseId)) {
                                    referencingCaseIds.add(caseId);
                                }
                            }
                        }
                    }
                } catch (Exception e) {
                    System.debug('Error parsing Referenced_By__c: ' + e.getMessage());
                }

                // Add to affected line items list
                Map<String, Object> lineItemData = new Map<String, Object>();
                lineItemData.put('id', item.Id);
                lineItemData.put('name', item.Name);
                affectedLineItems.add(lineItemData);
            }

            // Build alert data
            alertData.put('hasData', true);
            alertData.put('billId', billId);
            alertData.put('referencedByCount', referencedByCount);
            alertData.put('referencingCasesCount', referencingCaseIds.size());
            alertData.put('affectedLineItemsCount', lineItems.size());
            alertData.put('affectedLineItems', affectedLineItems);
            alertData.put('alertType', 'referencedBy');
            alertData.put('severity', 'info');

            return alertData;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getBillDuplicateAlert error: ' + e.getMessage());
            Map<String, Object> errorData = new Map<String, Object>();
            errorData.put('hasData', false);
            errorData.put('error', e.getMessage());
            return errorData;
        }
    }

    /**
     * @description Get duplicate alert data for Bill Line Item page layout
     * ✨ NEW for MVADM-185: Lightweight alert component with matchingFields
     * @param lineItemId The Bill Line Item record ID
     * @return Map<String, Object> Alert data with matches and matching fields
     */
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getLineItemDuplicateAlert(Id lineItemId) {
        try {
            Map<String, Object> alertData = new Map<String, Object>();

            // Input validation
            if (lineItemId == null) {
                alertData.put('hasData', false);
                return alertData;
            }

            // Query line item with Referenced_By data (historical cases only)
            List<Bill_Line_Item__c> lineItems = [
                SELECT Id, Name, Referenced_By__c,
                       Bill__r.External_Id__c, Bill__r.Bill_Case_Data__r.CaseNumber
                FROM Bill_Line_Item__c
                WHERE Id = :lineItemId
                WITH SECURITY_ENFORCED
                LIMIT 1
            ];

            if (lineItems.isEmpty()) {
                alertData.put('hasData', false);
                return alertData;
            }

            Bill_Line_Item__c lineItem = lineItems[0];

            // Check if referenced by others (historical case scenario)
            if (String.isBlank(lineItem.Referenced_By__c)) {
                alertData.put('hasData', false);
                return alertData;
            }

            // Parse Referenced_By__c (enhanced with matchingFields)
            Integer referencedByCount = 0;
            Set<String> referencingCaseIds = new Set<String>();
            Set<String> referencingCaseNumbers = new Set<String>();
            List<Map<String, Object>> references = new List<Map<String, Object>>();

            try {
                // Try to parse as new format (array of objects) first
                List<Object> referencedByData = (List<Object>) JSON.deserializeUntyped(
                    lineItem.Referenced_By__c
                );

                for (Object refObj : referencedByData) {
                    if (refObj instanceof Map<String, Object>) {
                        // New format: object with recordId, matchingFields, etc.
                        Map<String, Object> refMap = (Map<String, Object>) refObj;
                        String recordId = (String) refMap.get('recordId');
                        String caseId = (String) refMap.get('caseId');
                        String caseNumber = (String) refMap.get('caseNumber');
                        String matchType = (String) refMap.get('matchType');
                        List<Object> matchingFields = (List<Object>) refMap.get('matchingFields');

                        referencedByCount++;
                        if (String.isNotBlank(caseId)) {
                            referencingCaseIds.add(caseId);
                        }
                        if (String.isNotBlank(caseNumber)) {
                            referencingCaseNumbers.add(caseNumber);
                        }

                        // Add to references list for detailed display
                        Map<String, Object> reference = new Map<String, Object>();
                        reference.put('recordId', recordId);
                        reference.put('recordName', refMap.get('recordName'));
                        reference.put('caseId', caseId);
                        reference.put('caseNumber', caseNumber);
                        reference.put('matchType', matchType);
                        reference.put('matchingFields', matchingFields);
                        references.add(reference);

                    } else if (refObj instanceof String) {
                        // Old format: simple string ID (backward compatibility)
                        referencedByCount++;
                        referencingCaseIds.add((String) refObj);
                    }
                }
            } catch (Exception e) {
                System.debug('Error parsing Referenced_By__c: ' + e.getMessage());
                alertData.put('hasData', false);
                return alertData;
            }

            // Build alert data
            alertData.put('hasData', true);
            alertData.put('lineItemId', lineItemId);
            alertData.put('lineItemName', lineItem.Name);
            alertData.put('referencedByCount', referencedByCount);
            alertData.put('referencingCasesCount', referencingCaseIds.size());
            alertData.put('references', references); // ✨ NEW: Detailed references with matchingFields
            alertData.put('alertType', 'referencedBy');
            alertData.put('severity', 'info');
            alertData.put('billExternalId', lineItem.Bill__r.External_Id__c);
            alertData.put('caseNumber', lineItem.Bill__r.Bill_Case_Data__r.CaseNumber);

            return alertData;

        } catch (Exception e) {
            System.debug('TRM_DuplicateDetectionApi.getLineItemDuplicateAlert error: ' + e.getMessage());
            Map<String, Object> errorData = new Map<String, Object>();
            errorData.put('hasData', false);
            errorData.put('error', e.getMessage());
            return errorData;
        }
    }
}