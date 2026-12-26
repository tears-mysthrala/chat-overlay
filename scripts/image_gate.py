"""Evaluate the pinned Grype JSON format without severity filters or exceptions."""


def findings(report):
    descriptor = report["descriptor"]
    if descriptor["db"]["status"]["valid"] is not True:
        raise ValueError("Invalid vulnerability database")
    config = descriptor["configuration"]
    if config["vex-documents"] or config["only-fixed"] or config["ignore-wontfix"]:
        raise ValueError("Filtered scan is not acceptable")
    matches = report["matches"]
    if not isinstance(matches, list) or report.get("ignoredMatches", []) != []:
        raise ValueError("Malformed or suppressed findings")
    return matches
