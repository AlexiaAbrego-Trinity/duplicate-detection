/**
 * @description Test class for TRM_CleanupDeletedReferencesQueueable
 * @author Trinity Development Team
 * @date 2026-03-19
 */
@isTest
private class TRM_CleanupDeletedRefsQueueableTest {

    @testSetup
    static void setupTestData() {
        // Create test Case
        Case testCase = new Case(
            Subject = 'Test Case for Cleanup',
            Status = 'New'
        );
        insert testCase;

        // Create test Bill with Patient ID
        Bill__c bill = new Bill__c(
            Name = 'Test Bill',
            Patient_Id__c = 'PAT-CLEANUP-001',
            Bill_Case_Data__c = testCase.Id
        );
        insert bill;

        // Create Line Items with bidirectional references
        List<Bill_Line_Item__c> items = new List<Bill_Line_Item__c>();
        for (Integer i = 0; i < 5; i++) {
            items.add(new Bill_Line_Item__c(
                Bill__c = bill.Id,
                CPT_HCPCS_NDC__c = '99213',
                Charge__c = 100.00 + i,
                Service_Start_Date__c = Date.today(),
                Service_End_Date__c = Date.today()
            ));
        }
        insert items;
    }

    @isTest
    static void test_CleanupReferences_SingleRecord() {
        // Get test data
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Setup: Item 0 has references to Item 1 and Item 2
        Bill_Line_Item__c item0 = items[0];
        item0.Referenced_By__c = JSON.serialize(new List<Map<String, Object>>{
            new Map<String, Object>{'recordId' => items[1].Id, 'matchType' => 'Exact'},
            new Map<String, Object>{'recordId' => items[2].Id, 'matchType' => 'Potential'}
        });
        update item0;

        // Simulate deletion of Item 1
        Set<Id> deletedIds = new Set<Id>{items[1].Id};

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds
        ));
        Test.stopTest();

        // Verify: Item 0 should only have reference to Item 2 now
        Bill_Line_Item__c updatedItem = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :item0.Id];
        System.assertNotEquals(null, updatedItem.Referenced_By__c, 'Should still have references');

        List<Object> refs = (List<Object>) JSON.deserializeUntyped(updatedItem.Referenced_By__c);
        System.assertEquals(1, refs.size(), 'Should have 1 reference remaining');

        Map<String, Object> ref = (Map<String, Object>) refs[0];
        System.assertEquals(String.valueOf(items[2].Id), ref.get('recordId'), 'Should keep Item 2 reference');
    }

    @isTest
    static void test_CleanupReferences_AllReferencesRemoved() {
        // Get test data
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Setup: Item 0 has reference to Item 1 only
        Bill_Line_Item__c item0 = items[0];
        item0.Referenced_By__c = JSON.serialize(new List<Map<String, Object>>{
            new Map<String, Object>{'recordId' => items[1].Id, 'matchType' => 'Exact'}
        });
        update item0;

        // Simulate deletion of Item 1
        Set<Id> deletedIds = new Set<Id>{items[1].Id};

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds
        ));
        Test.stopTest();

        // Verify: Item 0 should have null Referenced_By__c
        Bill_Line_Item__c updatedItem = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :item0.Id];
        System.assertEquals(null, updatedItem.Referenced_By__c, 'Should have null Referenced_By__c when all refs removed');
    }

    @isTest
    static void test_CleanupReferences_MultipleRecords() {
        // Get test data
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Setup: Multiple items have references to Item 1
        items[0].Referenced_By__c = JSON.serialize(new List<Map<String, Object>>{
            new Map<String, Object>{'recordId' => items[1].Id, 'matchType' => 'Exact'}
        });
        items[2].Referenced_By__c = JSON.serialize(new List<Map<String, Object>>{
            new Map<String, Object>{'recordId' => items[1].Id, 'matchType' => 'Potential'},
            new Map<String, Object>{'recordId' => items[3].Id, 'matchType' => 'Exact'}
        });
        update new List<Bill_Line_Item__c>{items[0], items[2]};

        // Simulate deletion of Item 1
        Set<Id> deletedIds = new Set<Id>{items[1].Id};

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds
        ));
        Test.stopTest();

        // Verify: Item 0 should have null, Item 2 should have only Item 3
        Bill_Line_Item__c updatedItem0 = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :items[0].Id];
        Bill_Line_Item__c updatedItem2 = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :items[2].Id];

        System.assertEquals(null, updatedItem0.Referenced_By__c, 'Item 0 should have null');
        System.assertNotEquals(null, updatedItem2.Referenced_By__c, 'Item 2 should still have references');

        List<Object> refs = (List<Object>) JSON.deserializeUntyped(updatedItem2.Referenced_By__c);
        System.assertEquals(1, refs.size(), 'Item 2 should have 1 reference');
    }




    @isTest
    static void test_CleanupReferences_OldStringFormat() {
        // Test backward compatibility with old string format
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Setup: Item 0 has old format (simple string IDs)
        Bill_Line_Item__c item0 = items[0];
        item0.Referenced_By__c = JSON.serialize(new List<String>{
            String.valueOf(items[1].Id),
            String.valueOf(items[2].Id)
        });
        update item0;

        // Simulate deletion of Item 1
        Set<Id> deletedIds = new Set<Id>{items[1].Id};

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds
        ));
        Test.stopTest();

        // Verify: Item 0 should only have Item 2 reference
        Bill_Line_Item__c updatedItem = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :item0.Id];
        System.assertNotEquals(null, updatedItem.Referenced_By__c, 'Should still have references');

        List<Object> refs = (List<Object>) JSON.deserializeUntyped(updatedItem.Referenced_By__c);
        System.assertEquals(1, refs.size(), 'Should have 1 reference remaining');
    }

    @isTest
    static void test_CleanupReferences_NoReferencedByField() {
        // Test items with no Referenced_By__c field
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Simulate deletion of Item 1
        Set<Id> deletedIds = new Set<Id>{items[1].Id};

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds
        ));
        Test.stopTest();

        // Verify: No errors, items unchanged
        List<Bill_Line_Item__c> updatedItems = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c];
        for (Bill_Line_Item__c item : updatedItems) {
            System.assertEquals(null, item.Referenced_By__c, 'Should remain null');
        }
    }

    @isTest
    static void test_CleanupReferences_InvalidJSON() {
        // Test handling of invalid JSON
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Setup: Item 0 has invalid JSON
        Bill_Line_Item__c item0 = items[0];
        item0.Referenced_By__c = 'INVALID JSON {{{';
        update item0;

        // Simulate deletion of Item 1
        Set<Id> deletedIds = new Set<Id>{items[1].Id};

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds
        ));
        Test.stopTest();

        // Verify: Item should remain unchanged (error caught)
        Bill_Line_Item__c updatedItem = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :item0.Id];
        System.assertEquals('INVALID JSON {{{', updatedItem.Referenced_By__c, 'Should remain unchanged on error');
    }

    @isTest
    static void test_CleanupReferences_NoMatchingReferences() {
        // Test when deleted IDs don't match any references
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Setup: Item 0 has references to Item 2 and Item 3
        Bill_Line_Item__c item0 = items[0];
        item0.Referenced_By__c = JSON.serialize(new List<Map<String, Object>>{
            new Map<String, Object>{'recordId' => items[2].Id, 'matchType' => 'Exact'},
            new Map<String, Object>{'recordId' => items[3].Id, 'matchType' => 'Potential'}
        });
        update item0;

        // Simulate deletion of Item 1 (not referenced)
        Set<Id> deletedIds = new Set<Id>{items[1].Id};

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds
        ));
        Test.stopTest();

        // Verify: Item 0 should remain unchanged
        Bill_Line_Item__c updatedItem = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :item0.Id];
        List<Object> refs = (List<Object>) JSON.deserializeUntyped(updatedItem.Referenced_By__c);
        System.assertEquals(2, refs.size(), 'Should still have 2 references');
    }

    @isTest
    static void test_CleanupReferences_WithOffset() {
        // Test constructor with offset parameter
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Setup: Item 0 has reference to Item 1
        Bill_Line_Item__c item0 = items[0];
        item0.Referenced_By__c = JSON.serialize(new List<Map<String, Object>>{
            new Map<String, Object>{'recordId' => items[1].Id, 'matchType' => 'Exact'}
        });
        update item0;

        // Simulate deletion of Item 1 with offset
        Set<Id> deletedIds = new Set<Id>{items[1].Id};

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds,
            0  // offset parameter
        ));
        Test.stopTest();

        // Verify: Item 0 should have null Referenced_By__c
        Bill_Line_Item__c updatedItem = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :item0.Id];
        System.assertEquals(null, updatedItem.Referenced_By__c, 'Should have null Referenced_By__c');
    }

    @isTest
    static void test_CleanupReferences_EmptyDeletedIds() {
        // Test with empty deleted IDs set
        Bill__c bill = [SELECT Id, Patient_Id__c FROM Bill__c LIMIT 1];
        List<Bill_Line_Item__c> items = [SELECT Id FROM Bill_Line_Item__c ORDER BY Id];

        // Setup: Item 0 has references
        Bill_Line_Item__c item0 = items[0];
        item0.Referenced_By__c = JSON.serialize(new List<Map<String, Object>>{
            new Map<String, Object>{'recordId' => items[1].Id, 'matchType' => 'Exact'}
        });
        update item0;

        // Empty deleted IDs
        Set<Id> deletedIds = new Set<Id>();

        Test.startTest();
        System.enqueueJob(new TRM_CleanupDeletedReferencesQueueable(
            bill.Patient_Id__c,
            deletedIds
        ));
        Test.stopTest();

        // Verify: Item 0 should remain unchanged
        Bill_Line_Item__c updatedItem = [SELECT Id, Referenced_By__c FROM Bill_Line_Item__c WHERE Id = :item0.Id];
        List<Object> refs = (List<Object>) JSON.deserializeUntyped(updatedItem.Referenced_By__c);
        System.assertEquals(1, refs.size(), 'Should still have 1 reference');
    }
}