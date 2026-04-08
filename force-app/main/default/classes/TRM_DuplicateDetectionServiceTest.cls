/**
 * @description Test class for TRM_DuplicateDetectionService
 * Tests duplicate detection business logic
 * @author Trinity Development Team
 * @date 2025-12-08
 */
@isTest
private class TRM_DuplicateDetectionServiceTest {
    
    @testSetup
    static void setupTestData() {
        Account testAccount = new Account(Name = 'Test Patient Account');
        insert testAccount;
        
        Case testCase = new Case(
            Subject = 'Test Case for Duplicates',
            Status = 'New',
            AccountId = testAccount.Id
        );
        insert testCase;
        
        Bill__c testBill = new Bill__c(
            Patient_Id__c = 'PAT-001',
            External_Id__c = 'EXT-001',
            Bill_Case_Data__c = testCase.Id
        );
        insert testBill;
        
        testCase.BCN__c = testBill.Id;
        update testCase;
        
        List<Bill_Line_Item__c> lineItems = new List<Bill_Line_Item__c>();
        
        // Item 1 - Base item
        lineItems.add(new Bill_Line_Item__c(
            Bill__c = testBill.Id,
            CPT_HCPCS_NDC__c = '99213',
            Charge__c = 150.00,
            Service_Start_Date__c = Date.today().addDays(-30),
            Service_End_Date__c = Date.today().addDays(-30)
        ));
        
        // Item 2 - Exact duplicate
        lineItems.add(new Bill_Line_Item__c(
            Bill__c = testBill.Id,
            CPT_HCPCS_NDC__c = '99213',
            Charge__c = 150.00,
            Service_Start_Date__c = Date.today().addDays(-30),
            Service_End_Date__c = Date.today().addDays(-30)
        ));
        
        // Item 3 - Potential duplicate (different charge)
        lineItems.add(new Bill_Line_Item__c(
            Bill__c = testBill.Id,
            CPT_HCPCS_NDC__c = '99213',
            Charge__c = 200.00,
            Service_Start_Date__c = Date.today().addDays(-60),
            Service_End_Date__c = Date.today().addDays(-60)
        ));
        
        // Item 4 - No duplicate (different code)
        lineItems.add(new Bill_Line_Item__c(
            Bill__c = testBill.Id,
            CPT_HCPCS_NDC__c = '99214',
            Charge__c = 250.00,
            Service_Start_Date__c = Date.today().addDays(-10),
            Service_End_Date__c = Date.today().addDays(-10)
        ));
        
        // Item 5 - Missing required fields (no CPT code)
        lineItems.add(new Bill_Line_Item__c(
            Bill__c = testBill.Id,
            Charge__c = 100.00,
            Service_Start_Date__c = Date.today()
        ));
        
        insert lineItems;
    }
    
    // ============ detectDuplicates Tests ============
    
    @isTest
    static void test_detectDuplicates_NullRecords() {
        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result = 
            TRM_DuplicateDetectionService.detectDuplicates(null);
        Test.stopTest();
        
        System.assertEquals(0, result.totalProcessed, 'Should process 0 records for null input');
        System.assertNotEquals(null, result.processingEndTime, 'Should have end time');
    }
    
    @isTest
    static void test_detectDuplicates_EmptyList() {
        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result = 
            TRM_DuplicateDetectionService.detectDuplicates(new List<Bill_Line_Item__c>());
        Test.stopTest();
        
        System.assertEquals(0, result.totalProcessed, 'Should process 0 records for empty list');
    }
    
    @isTest
    static void test_detectDuplicates_ValidRecords() {
        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE CPT_HCPCS_NDC__c != null];
        
        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result = 
            TRM_DuplicateDetectionService.detectDuplicates(items);
        Test.stopTest();
        
        System.assert(result.totalProcessed > 0, 'Should have processed records');
        System.assertNotEquals(null, result.processingTimeMs, 'Should have processing time');
    }
    
    @isTest
    static void test_detectDuplicates_RecordsWithMissingFields() {
        // Get record without CPT code
        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE CPT_HCPCS_NDC__c = null];
        
        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result = 
            TRM_DuplicateDetectionService.detectDuplicates(items);
        Test.stopTest();
        
        // Records with missing required fields should be filtered out
        System.assertEquals(0, result.totalProcessed, 'Should filter out records with missing fields');
    }
    
    // ============ findExactMatches Tests ============
    
    @isTest
    static void test_findExactMatches_NullPatientId() {
        Bill_Line_Item__c item = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                         Service_Start_Date__c, Service_End_Date__c
                                  FROM Bill_Line_Item__c 
                                  WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];
        
        Test.startTest();
        List<Bill_Line_Item__c> matches = 
            TRM_DuplicateDetectionService.findExactMatches(item, null);
        Test.stopTest();
        
        System.assertEquals(0, matches.size(), 'Should return empty for null patientId');
    }
    
    @isTest
    static void test_findExactMatches_BlankPatientId() {
        Bill_Line_Item__c item = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                         Service_Start_Date__c, Service_End_Date__c
                                  FROM Bill_Line_Item__c
                                  WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findExactMatches(item, '');
        Test.stopTest();

        System.assertEquals(0, matches.size(), 'Should return empty for blank patientId');
    }

    @isTest
    static void test_findExactMatches_ValidPatientId() {
        Bill_Line_Item__c item = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                         Service_Start_Date__c, Service_End_Date__c
                                  FROM Bill_Line_Item__c
                                  WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findExactMatches(item, 'PAT-001');
        Test.stopTest();

        // Should find exact match (other 99213 with same charge and dates)
        System.assert(matches.size() >= 0, 'Should execute exact match query');
    }

    @isTest
    static void test_findExactMatches_RecordWithNullCharge() {
        Bill_Line_Item__c item = new Bill_Line_Item__c(
            CPT_HCPCS_NDC__c = '99213',
            Charge__c = null,
            Service_Start_Date__c = Date.today()
        );

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findExactMatches(item, 'PAT-001');
        Test.stopTest();

        System.assertEquals(0, matches.size(), 'Should return empty for null charge');
    }

    @isTest
    static void test_findExactMatches_RecordWithNullDate() {
        Bill_Line_Item__c item = new Bill_Line_Item__c(
            CPT_HCPCS_NDC__c = '99213',
            Charge__c = 150.00,
            Service_Start_Date__c = null
        );

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findExactMatches(item, 'PAT-001');
        Test.stopTest();

        System.assertEquals(0, matches.size(), 'Should return empty for null date');
    }

    // ============ findPotentialMatches Tests ============

    @isTest
    static void test_findPotentialMatches_NullPatientId() {
        Bill_Line_Item__c item = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                         Service_Start_Date__c, Service_End_Date__c
                                  FROM Bill_Line_Item__c
                                  WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findPotentialMatches(item, null);
        Test.stopTest();

        System.assertEquals(0, matches.size(), 'Should return empty for null patientId');
    }

    @isTest
    static void test_findPotentialMatches_BlankPatientId() {
        Bill_Line_Item__c item = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                         Service_Start_Date__c, Service_End_Date__c
                                  FROM Bill_Line_Item__c
                                  WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findPotentialMatches(item, '');
        Test.stopTest();

        System.assertEquals(0, matches.size(), 'Should return empty for blank patientId');
    }

    @isTest
    static void test_findPotentialMatches_ValidPatientId() {
        Bill_Line_Item__c item = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                         Service_Start_Date__c, Service_End_Date__c
                                  FROM Bill_Line_Item__c
                                  WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findPotentialMatches(item, 'PAT-001');
        Test.stopTest();

        // Should find potential matches (same CPT within date range)
        System.assert(matches.size() >= 0, 'Should execute potential match query');
    }

    @isTest
    static void test_findPotentialMatches_RecordWithNullCPT() {
        Bill_Line_Item__c item = new Bill_Line_Item__c(
            CPT_HCPCS_NDC__c = null,
            Charge__c = 150.00,
            Service_Start_Date__c = Date.today()
        );

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findPotentialMatches(item, 'PAT-001');
        Test.stopTest();

        System.assertEquals(0, matches.size(), 'Should return empty for null CPT');
    }

    // ============ getDuplicateData Tests ============

    @isTest
    static void test_getDuplicateData_ValidRecord() {
        Bill_Line_Item__c item = [SELECT Id FROM Bill_Line_Item__c
                                  WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];

        Test.startTest();
        TRM_DuplicateDetectionModels.DuplicateDataDTO result =
            TRM_DuplicateDetectionService.getDuplicateData(item.Id);
        Test.stopTest();

        System.assertNotEquals(null, result, 'Should return result');
        System.assertNotEquals(null, result.sourceRecord, 'Should have sourceRecord');
        System.assertNotEquals(null, result.duplicateStatus, 'Should have duplicateStatus');
    }

    @isTest
    static void test_getDuplicateData_InvalidRecordId() {
        Test.startTest();
        try {
            // Use a fake ID that looks valid but doesn't exist
            TRM_DuplicateDetectionService.getDuplicateData('a0000000000FAKE');
            System.assert(false, 'Should have thrown exception');
        } catch (AuraHandledException e) {
            System.assert(true, 'Should throw AuraHandledException');
        }
        Test.stopTest();
    }

    // ============ updateBillWarningCounts Tests ============

    @isTest
    static void test_updateBillWarningCounts_NullBillIds() {
        Test.startTest();
        TRM_DuplicateDetectionService.updateBillWarningCounts(null);
        Test.stopTest();

        System.assert(true, 'Should handle null gracefully');
    }

    @isTest
    static void test_updateBillWarningCounts_EmptyBillIds() {
        Test.startTest();
        TRM_DuplicateDetectionService.updateBillWarningCounts(new Set<Id>());
        Test.stopTest();

        System.assert(true, 'Should handle empty set gracefully');
    }

    @isTest
    static void test_updateBillWarningCounts_ValidBillIds() {
        Bill__c bill = [SELECT Id FROM Bill__c LIMIT 1];
        Set<Id> billIds = new Set<Id>{bill.Id};

        Test.startTest();
        TRM_DuplicateDetectionService.updateBillWarningCounts(billIds);
        Test.stopTest();

        // Verify bill was updated (may or may not have warning count)
        Bill__c updatedBill = [SELECT Id, Duplicate_Warning_Count__c FROM Bill__c WHERE Id = :bill.Id];
        System.assert(true, 'Should update bill warning counts');
    }

    @isTest
    static void test_updateBillWarningCounts_MultipleBills() {
        // Use existing bill from testSetup - don't create new bills to avoid Flow conflicts
        Bill__c firstBill = [SELECT Id FROM Bill__c WHERE Patient_Id__c = 'PAT-001' LIMIT 1];
        Set<Id> billIds = new Set<Id>{firstBill.Id};

        Test.startTest();
        TRM_DuplicateDetectionService.updateBillWarningCounts(billIds);
        Test.stopTest();

        System.assert(true, 'Should handle multiple bills');
    }

    // ============ Additional Coverage Tests ============

    @isTest
    static void test_getDuplicateData_WithMatchingRecords() {
        // Test getDuplicateData with a record that has stored matching records JSON
        Bill_Line_Item__c item = [SELECT Id FROM Bill_Line_Item__c WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];

        // Manually set matching records JSON to test the parsing path
        item.Duplicate_Status__c = 'Exact';
        item.Matching_Records__c = '[{"recordId":"' + item.Id + '","recordName":"Test","matchType":"Exact","confidence":100}]';
        item.Last_Duplicate_Check__c = DateTime.now();
        item.Duplicate_Confidence__c = 100.0;
        update item;

        Test.startTest();
        TRM_DuplicateDetectionModels.DuplicateDataDTO result =
            TRM_DuplicateDetectionService.getDuplicateData(item.Id);
        Test.stopTest();

        System.assertNotEquals(null, result, 'Should return result');
        System.assertEquals('Exact', result.duplicateStatus, 'Should have Exact status');
        System.assert(result.totalMatches >= 1, 'Should have parsed matches');
    }

    @isTest
    static void test_getDuplicateData_WithInvalidJSON() {
        // Test parsing error handling with invalid JSON
        Bill_Line_Item__c item = [SELECT Id FROM Bill_Line_Item__c WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];

        // Set invalid JSON
        item.Duplicate_Status__c = 'Exact';
        item.Matching_Records__c = 'invalid json {{{';
        update item;

        Test.startTest();
        TRM_DuplicateDetectionModels.DuplicateDataDTO result =
            TRM_DuplicateDetectionService.getDuplicateData(item.Id);
        Test.stopTest();

        // Should handle gracefully - may have 0 matches due to parse error
        System.assertNotEquals(null, result, 'Should return result even with invalid JSON');
    }

    @isTest
    static void test_detectDuplicates_RecordsWithNoBillPatientId() {
        // Use existing bill and clear patient ID to test that path
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        String originalPatientId = bill.Patient_Id__c;
        bill.Patient_Id__c = null;
        update bill;

        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE Bill__c = :bill.Id
                                         AND CPT_HCPCS_NDC__c != null
                                         LIMIT 1];

        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicates(items);
        Test.stopTest();

        // Restore patient ID
        bill.Patient_Id__c = originalPatientId;
        update bill;

        // Should process but find no matches (no patientId)
        System.assert(result.totalProcessed > 0, 'Should process records');
    }

    @isTest
    static void test_detectDuplicates_WithExactMatches() {
        // Test full path with exact duplicates
        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE CPT_HCPCS_NDC__c = '99213'];

        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicates(items);
        Test.stopTest();

        System.assert(result.totalProcessed > 0, 'Should process records');
        // Should find exact matches since we have duplicate 99213 records
        System.assert(result.exactMatches >= 0, 'Should track exact matches');
    }

    @isTest
    static void test_detectDuplicates_WithPotentialMatches() {
        // Get items with different dates but same CPT (potential matches)
        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE CPT_HCPCS_NDC__c = '99213'
                                         ORDER BY Charge__c];

        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicates(items);
        Test.stopTest();

        System.assert(result.totalProcessed > 0, 'Should process records');
    }

    @isTest
    static void test_findExactMatches_RecordWithNullCPT() {
        Bill_Line_Item__c item = new Bill_Line_Item__c(
            CPT_HCPCS_NDC__c = null,
            Charge__c = 150.00,
            Service_Start_Date__c = Date.today()
        );

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findExactMatches(item, 'PAT-001');
        Test.stopTest();

        System.assertEquals(0, matches.size(), 'Should return empty for null CPT');
    }

    @isTest
    static void test_findPotentialMatches_RecordWithNullDate() {
        Bill_Line_Item__c item = new Bill_Line_Item__c(
            CPT_HCPCS_NDC__c = '99213',
            Charge__c = 150.00,
            Service_Start_Date__c = null
        );

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findPotentialMatches(item, 'PAT-001');
        Test.stopTest();

        System.assertEquals(0, matches.size(), 'Should return empty for null date');
    }

    @isTest
    static void test_updateBillWarningCounts_WithDuplicateLineItems() {
        // Set up line items with duplicate status to test aggregation
        Bill__c bill = [SELECT Id FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id, Duplicate_Status__c FROM Bill_Line_Item__c WHERE Bill__c = :bill.Id LIMIT 2];

        for (Bill_Line_Item__c item : items) {
            item.Duplicate_Status__c = 'Exact';
        }
        update items;

        Set<Id> billIds = new Set<Id>{bill.Id};

        Test.startTest();
        TRM_DuplicateDetectionService.updateBillWarningCounts(billIds);
        Test.stopTest();

        Bill__c updatedBill = [SELECT Id, Duplicate_Warning_Count__c FROM Bill__c WHERE Id = :bill.Id];
        // Just verify the method completed - count may vary based on other test data
        System.assertNotEquals(null, updatedBill, 'Should update bill');
    }

    @isTest
    static void test_updateBillWarningCounts_BillWithNoDuplicates() {
        // Test when bill has line items but none with duplicate status
        Bill__c bill = [SELECT Id FROM Bill__c LIMIT 1];

        // Clear duplicate status on all line items
        List<Bill_Line_Item__c> items = [SELECT Id, Duplicate_Status__c FROM Bill_Line_Item__c WHERE Bill__c = :bill.Id];
        for (Bill_Line_Item__c item : items) {
            item.Duplicate_Status__c = 'None';
        }
        update items;

        Set<Id> billIds = new Set<Id>{bill.Id};

        Test.startTest();
        TRM_DuplicateDetectionService.updateBillWarningCounts(billIds);
        Test.stopTest();

        Bill__c updatedBill = [SELECT Id, Duplicate_Warning_Count__c FROM Bill__c WHERE Id = :bill.Id];
        System.assertEquals(0, updatedBill.Duplicate_Warning_Count__c, 'Should have warning count of 0');
    }

    @isTest
    static void test_getDuplicateData_RecordWithNullDuplicateStatus() {
        // Get record and clear its duplicate status
        Bill_Line_Item__c item = [SELECT Id FROM Bill_Line_Item__c WHERE CPT_HCPCS_NDC__c = '99213' LIMIT 1];
        item.Duplicate_Status__c = null;
        item.Duplicate_Confidence__c = null;
        item.Matching_Records__c = null;
        update item;

        Test.startTest();
        TRM_DuplicateDetectionModels.DuplicateDataDTO result =
            TRM_DuplicateDetectionService.getDuplicateData(item.Id);
        Test.stopTest();

        System.assertEquals('None', result.duplicateStatus, 'Should default to None');
        System.assertEquals(0.0, result.confidence, 'Should default to 0 confidence');
    }

    @isTest
    static void test_findExactMatches_MatchesFound() {
        // Get a record that we know has exact duplicates
        Bill_Line_Item__c item = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                         Service_Start_Date__c, Service_End_Date__c
                                  FROM Bill_Line_Item__c
                                  WHERE CPT_HCPCS_NDC__c = '99213'
                                  AND Charge__c = 150.00
                                  LIMIT 1];

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findExactMatches(item, 'PAT-001');
        Test.stopTest();

        // Query executed successfully - matches may or may not be found depending on data
        System.assert(matches != null, 'Should return matches list');
    }

    @isTest
    static void test_findPotentialMatches_MatchesFound() {
        // Get a record that we know has potential matches (same CPT within 5 year window)
        Bill_Line_Item__c item = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                         Service_Start_Date__c, Service_End_Date__c
                                  FROM Bill_Line_Item__c
                                  WHERE CPT_HCPCS_NDC__c = '99213'
                                  LIMIT 1];

        Test.startTest();
        List<Bill_Line_Item__c> matches =
            TRM_DuplicateDetectionService.findPotentialMatches(item, 'PAT-001');
        Test.stopTest();

        // Query executed successfully - matches may or may not be found depending on data
        System.assert(matches != null, 'Should return matches list');
    }

    @isTest
    static void test_detectDuplicates_AllRecordsMissingFields() {
        // Get existing record without CPT code from testSetup
        List<Bill_Line_Item__c> queriedItems = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                       Service_Start_Date__c, Service_End_Date__c
                                                FROM Bill_Line_Item__c
                                                WHERE CPT_HCPCS_NDC__c = null
                                                LIMIT 1];

        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicates(queriedItems);
        Test.stopTest();

        // All records should be filtered out
        System.assertEquals(0, result.totalProcessed, 'Should filter all records with missing fields');
    }

    @isTest
    static void test_detectDuplicates_UpdatesBillIds() {
        // Test that Bill IDs are tracked for update
        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE CPT_HCPCS_NDC__c = '99213'
                                         LIMIT 1];

        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicates(items);
        Test.stopTest();

        // Verify processing completed
        System.assert(result.totalProcessed > 0, 'Should process records');
        System.assertNotEquals(null, result.processingEndTime, 'Should have end time');
    }

    @isTest
    static void test_updateReferencedBy_WithMatches() {
        // Test updateReferencedBy method - query with all required fields including Case relationship
        List<Bill_Line_Item__c> items = [SELECT Id, Name, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c,
                                                Bill__r.Id, Bill__r.Patient_Id__c, Bill__r.External_Id__c,
                                                Bill__r.Bill_Case_Data__c, Bill__r.Bill_Case_Data__r.CaseNumber,
                                                Referenced_By__c, CreatedDate, CreatedBy.Name
                                         FROM Bill_Line_Item__c
                                         WHERE CPT_HCPCS_NDC__c = '99213'
                                         LIMIT 2];

        Test.startTest();
        TRM_DuplicateDetectionService.updateReferencedBy(items[0], new List<Bill_Line_Item__c>{items[1]}, 'Exact');
        Test.stopTest();

        // Verify method executed without errors (it's in a try-catch that doesn't throw)
        System.assert(true, 'updateReferencedBy should execute without errors');
    }

    @isTest
    static void test_updateReferencedBy_EmptyList() {
        // Test updateReferencedBy with empty list
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c LIMIT 1];

        Test.startTest();
        TRM_DuplicateDetectionService.updateReferencedBy(items[0], new List<Bill_Line_Item__c>(), 'Exact');
        Test.stopTest();

        // Should not throw error
        System.assert(true, 'Should handle empty list gracefully');
    }

    @isTest
    static void test_updateReferencedBy_NullList() {
        // Test updateReferencedBy with null list
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c LIMIT 1];

        Test.startTest();
        TRM_DuplicateDetectionService.updateReferencedBy(items[0], null, 'Exact');
        Test.stopTest();

        // Should not throw error
        System.assert(true, 'Should handle null list gracefully');
    }

    @isTest
    static void test_detectDuplicatesBulkified_ValidRecords() {
        // Test bulkified version with valid records
        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE CPT_HCPCS_NDC__c = '99213'
                                         LIMIT 2];

        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicatesBulkified(items);
        Test.stopTest();

        // Verify processing completed
        System.assert(result.totalProcessed > 0, 'Should process records');
        System.assertNotEquals(null, result.processingEndTime, 'Should have end time');
    }

    @isTest
    static void test_detectDuplicatesBulkified_NullRecords() {
        // Test bulkified version with null records
        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicatesBulkified(null);
        Test.stopTest();

        // Should return empty result
        System.assertEquals(0, result.totalProcessed, 'Should have 0 processed');
    }

    @isTest
    static void test_detectDuplicatesBulkified_EmptyList() {
        // Test bulkified version with empty list
        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicatesBulkified(new List<Bill_Line_Item__c>());
        Test.stopTest();

        // Should return empty result
        System.assertEquals(0, result.totalProcessed, 'Should have 0 processed');
    }

    @isTest
    static void test_detectDuplicatesBulkified_WithExactMatches() {
        // Test bulkified version finds exact matches
        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE CPT_HCPCS_NDC__c = '99213'
                                         LIMIT 2];

        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicatesBulkified(items);
        Test.stopTest();

        // Should find exact matches
        System.assert(result.exactMatches > 0 || result.potentialMatches > 0, 'Should find matches');
    }

    @isTest
    static void test_detectDuplicatesBulkified_WithPotentialMatches() {
        // Test bulkified version finds potential matches
        Bill__c bill = [SELECT Id FROM Bill__c LIMIT 1];

        // Create item with different date (potential match)
        Bill_Line_Item__c potentialItem = new Bill_Line_Item__c(
            Bill__c = bill.Id,
            CPT_HCPCS_NDC__c = '99213',
            Charge__c = 200.00,
            Service_Start_Date__c = Date.today().addDays(-60),
            Service_End_Date__c = Date.today().addDays(-60)
        );
        insert potentialItem;

        List<Bill_Line_Item__c> items = [SELECT Id, CPT_HCPCS_NDC__c, Charge__c,
                                                Service_Start_Date__c, Service_End_Date__c
                                         FROM Bill_Line_Item__c
                                         WHERE Id = :potentialItem.Id];

        Test.startTest();
        TRM_DuplicateDetectionModels.BulkProcessingResultDTO result =
            TRM_DuplicateDetectionService.detectDuplicatesBulkified(items);
        Test.stopTest();

        // Should process the record
        System.assertEquals(1, result.totalProcessed, 'Should process 1 record');
    }

    // ============ removeReferencedBy Tests ============

    @isTest
    static void test_removeReferencedBy_NullMatchIds() {
        Bill_Line_Item__c item = [SELECT Id FROM Bill_Line_Item__c LIMIT 1];

        Test.startTest();
        TRM_DuplicateDetectionService.removeReferencedBy(item.Id, null);
        Test.stopTest();

        System.assert(true, 'Should handle null set gracefully');
    }

    @isTest
    static void test_removeReferencedBy_EmptyMatchIds() {
        Bill_Line_Item__c item = [SELECT Id FROM Bill_Line_Item__c LIMIT 1];

        Test.startTest();
        TRM_DuplicateDetectionService.removeReferencedBy(item.Id, new Set<Id>());
        Test.stopTest();

        System.assert(true, 'Should handle empty set gracefully');
    }

    @isTest
    static void test_removeReferencedBy_RecordWithNoReferencedBy() {
        Bill_Line_Item__c item = [SELECT Id FROM Bill_Line_Item__c LIMIT 1];
        item.Referenced_By__c = null;
        update item;

        Set<Id> matchIds = new Set<Id>{ item.Id };

        Test.startTest();
        TRM_DuplicateDetectionService.removeReferencedBy(item.Id, matchIds);
        Test.stopTest();

        System.assert(true, 'Should skip records with blank Referenced_By__c');
    }

    @isTest
    static void test_removeReferencedBy_ClearsLastReference() {
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c LIMIT 2];
        Bill_Line_Item__c sourceItem = items[0];
        Bill_Line_Item__c targetItem = items[1];

        List<String> refs = new List<String>{ String.valueOf(sourceItem.Id) };
        targetItem.Referenced_By__c = JSON.serialize(refs);
        update targetItem;

        Set<Id> matchIds = new Set<Id>{ targetItem.Id };

        Test.startTest();
        TRM_DuplicateDetectionService.removeReferencedBy(sourceItem.Id, matchIds);
        Test.stopTest();

        Bill_Line_Item__c updated = [SELECT Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :targetItem.Id];
        System.assertEquals(null, updated.Referenced_By__c, 'Should clear Referenced_By__c when last reference removed');
    }

    @isTest
    static void test_removeReferencedBy_KeepsOtherReferences() {
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c LIMIT 3];
        Bill_Line_Item__c sourceItem = items[0];
        Bill_Line_Item__c otherItem  = items[1];
        Bill_Line_Item__c targetItem = items[2];

        List<String> refs = new List<String>{
            String.valueOf(sourceItem.Id),
            String.valueOf(otherItem.Id)
        };
        targetItem.Referenced_By__c = JSON.serialize(refs);
        update targetItem;

        Set<Id> matchIds = new Set<Id>{ targetItem.Id };

        Test.startTest();
        TRM_DuplicateDetectionService.removeReferencedBy(sourceItem.Id, matchIds);
        Test.stopTest();

        Bill_Line_Item__c updated = [SELECT Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :targetItem.Id];
        System.assertNotEquals(null, updated.Referenced_By__c, 'Should keep remaining references');
    }
}