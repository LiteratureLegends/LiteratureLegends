//
//  DiscoverNavigationUITests.swift
//  LiteratureLegendsUITests
//
//  Regression test: opening a paper from Discover search results used to bounce back to the
//  Discover page right after the detail appeared (Back then showed the detail).
//  Launches DiscoverUITestHarness (DEBUG only, mock services, no login, no network).
//

import XCTest

final class DiscoverNavigationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestDiscover"]
        app.launch()
    }

    func testLogoutFromDiscoverProfileReturnsToLogin() {
        app.buttons["Open profile"].tap()
        let logout = app.buttons["Log out"]
        XCTAssertTrue(logout.waitForExistence(timeout: 5))
        if !logout.isHittable { app.swipeUp() }
        logout.tap()
        XCTAssertTrue(app.navigationBars["Log in"].waitForExistence(timeout: 5))
    }

    func testProfileUsesSignedInAccountAndSavesEditedName() {
        app.buttons["Open profile"].tap()
        XCTAssertTrue(app.staticTexts["Test User"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["test@example.com"].firstMatch.exists)
        app.buttons["Edit profile"].tap()
        let field = app.textFields["profileFullName"]
        field.tap()
        field.typeText(" Jr")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Test User Jr"].firstMatch.waitForExistence(timeout: 5))
    }

    func testAppearanceSelectionPersistsAfterRelaunch() {
        app.buttons["Open profile"].tap()
        app.buttons["Settings"].tap()
        let choices = app.segmentedControls.firstMatch
        let original = ["System", "Light", "Dark"].first { choices.buttons[$0].isSelected } ?? "System"
        defer { choices.buttons[original].tap() }
        for mode in ["Light", "Dark"] {
            choices.buttons[mode].tap()
            XCTAssertTrue(choices.buttons[mode].isSelected)
        }

        app.terminate()
        app.launch()
        app.buttons["Open profile"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(choices.buttons["Dark"].isSelected)
        choices.buttons["System"].tap()
        XCTAssertTrue(choices.buttons["System"].isSelected)
    }

    func testOpeningAPaperStaysOnDetailAndBackReturnsToResults() {
        let findPaper = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Find a paper")).firstMatch
        XCTAssertTrue(findPaper.waitForExistence(timeout: 5))
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        capture("Home")
        app.buttons["All projects"].tap()
        XCTAssertTrue(app.staticTexts["Graph neural networks survey"].waitForExistence(timeout: 5))
        capture("Projects")
        app.tabBars.buttons["Home"].tap()
        findPaper.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        search.typeText("Geoffrey Hinton\n")

        let firstResult = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Geoffrey Hinton study #1,")).firstMatch
        XCTAssertTrue(firstResult.waitForExistence(timeout: 5), "Search results did not appear")
        capture("Search")
        firstResult.tap()

        let detailBar = app.navigationBars["Paper"]
        XCTAssertTrue(detailBar.waitForExistence(timeout: 5), "Paper detail did not open")

        // The bug pushed Discover back on top within a moment; give it time to happen.
        let stillOnDetail = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: detailBar)
        stillOnDetail.isInverted = true
        wait(for: [stillOnDetail], timeout: 3)
        XCTAssertTrue(detailBar.exists, "Detail screen was replaced")

        detailBar.buttons.firstMatch.tap()  // Back
        XCTAssertTrue(firstResult.waitForExistence(timeout: 5), "Back did not return to the results")
        XCTAssertFalse(detailBar.exists)
    }

    func testFirstPaperCreatesProjectAndUpdatesHome() {
        app.terminate()
        app.launchArguments.append("-UITestEmptyProjects")
        app.launch()
        app.tabBars.buttons["Projects"].tap()
        let firstPaper = app.buttons["Find your first paper"]
        XCTAssertTrue(firstPaper.waitForExistence(timeout: 5))
        capture("First project")
        firstPaper.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        search.typeText("Climate migration\n")
        let result = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Climate Migration study #1,")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()
        let save = app.buttons["Save to project"]
        if !save.isHittable { app.swipeUp() }
        save.tap()
        let newProject = app.buttons["New project"]
        XCTAssertTrue(newProject.waitForExistence(timeout: 5))
        capture("Save to project")
        newProject.tap()
        app.buttons["Create"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Saved to ")).firstMatch.waitForExistence(timeout: 5))
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["Continue researching"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Climate Migration study #1"].exists)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
