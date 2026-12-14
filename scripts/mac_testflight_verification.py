"""Read back TestFlight distribution before issuing a local release receipt."""
import time


def records(request, resource):
    prefix = "https://api.appstoreconnect.apple.com/v1/"
    while True:
        page = request("GET", resource)
        yield from page["data"]
        next_url = page.get("links", {}).get("next")
        if not next_url:
            return
        if not next_url.startswith(prefix):
            raise ValueError("Unexpected App Store Connect pagination URL")
        resource = next_url[len(prefix):]


def group_contains_build(request, group_id, build_id):
    return any(row["id"] == build_id and row["type"] == "builds"
               for row in records(request, f"betaGroups/{group_id}/relationships/builds"))


def verify_distribution(request, build_id, group_id, expected, *, attempts=12, delay=5):
    for attempt in range(attempts):
        rows = records(request, f"builds/{build_id}/betaBuildLocalizations")
        notes = {row["attributes"]["locale"]: row["attributes"].get("whatsNew") for row in rows}
        mismatched = [locale for locale, text in expected.items() if notes.get(locale) != text]
        linked = group_contains_build(request, group_id, build_id)
        beta = request("GET", f"builds/{build_id}/buildBetaDetail")["data"]["attributes"]
        state = beta["internalBuildState"]
        if not mismatched and linked and state == "IN_BETA_TESTING":
            return {locale: notes[locale] for locale in expected}, state
        if attempt + 1 < attempts:
            time.sleep(delay)
    raise RuntimeError(f"TestFlight readback failed for {build_id}: mismatched locales={mismatched}, "
                       f"group {group_id} linked={linked}, internalBuildState={state}")
