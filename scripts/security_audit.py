#!/usr/bin/env python3
"""security_audit.py - audit de securite gratuit (remplace Security Hub / Inspector en version simple).

Verifie avec boto3 (AWS CLI credentials du Learner Lab) :
  S3 (acces public bloque, chiffrement, versioning), Security Groups (SSH/RDP ouverts),
  EC2 (IMDSv2, volumes chiffres, IP publique), CloudTrail (actif, validation des fichiers),
  GuardDuty, AWS Config.

Usage :  python3 scripts/security_audit.py --project medicare-tunis [--region us-east-1] [--json rapport.json]
Code de sortie : 0 = tout conforme, 1 = au moins un ecart.
"""
import argparse
import json
import sys

import boto3
from botocore.exceptions import ClientError

results = []


def check(name, ok, detail=""):
    results.append({"check": name, "status": "PASS" if ok else "FAIL", "detail": detail})


def safe(fn, name):
    try:
        fn()
    except ClientError as e:
        code = e.response["Error"]["Code"]
        results.append({"check": name, "status": "SKIP", "detail": f"Acces refuse ou indisponible ({code})"})


def audit_s3(s3, project):
    for b in s3.list_buckets()["Buckets"]:
        name = b["Name"]
        if not name.startswith(project):
            continue
        try:
            pab = s3.get_public_access_block(Bucket=name)["PublicAccessBlockConfiguration"]
            check(f"S3 {name}: acces public bloque", all(pab.values()))
        except ClientError:
            check(f"S3 {name}: acces public bloque", False, "aucun blocage configure")
        try:
            s3.get_bucket_encryption(Bucket=name)
            check(f"S3 {name}: chiffrement au repos", True)
        except ClientError:
            check(f"S3 {name}: chiffrement au repos", False)
        v = s3.get_bucket_versioning(Bucket=name).get("Status")
        check(f"S3 {name}: versioning", v == "Enabled", f"statut={v}")


def audit_ec2(ec2, project):
    sgs = ec2.describe_security_groups()["SecurityGroups"]
    for sg in sgs:
        for perm in sg["IpPermissions"]:
            open_world = any(r.get("CidrIp") == "0.0.0.0/0" for r in perm.get("IpRanges", []))
            lo, hi = perm.get("FromPort", 0), perm.get("ToPort", 65535)
            for port, label in ((22, "SSH"), (3389, "RDP")):
                if open_world and lo <= port <= hi:
                    check(f"SG {sg['GroupName']}: {label} ouvert a Internet", False, sg["GroupId"])
    if not any(r["status"] == "FAIL" and "ouvert a Internet" in r["check"] for r in results):
        check("SG: aucun SSH/RDP ouvert a 0.0.0.0/0", True)

    reservations = ec2.describe_instances(
        Filters=[{"Name": "tag:Project", "Values": [project]}, {"Name": "instance-state-name", "Values": ["running", "pending", "stopped"]}]
    )["Reservations"]
    for r in reservations:
        for i in r["Instances"]:
            iid = i["InstanceId"]
            tags = {t["Key"]: t["Value"] for t in i.get("Tags", [])}
            role = tags.get("Role", "")
            check(f"EC2 {iid} ({role}): IMDSv2 obligatoire", i["MetadataOptions"].get("HttpTokens") == "required")
            if role == "internal-app":
                check(f"EC2 {iid} ({role}): pas d'IP publique", not i.get("PublicIpAddress"))
            for m in i.get("BlockDeviceMappings", []):
                vol = ec2.describe_volumes(VolumeIds=[m["Ebs"]["VolumeId"]])["Volumes"][0]
                check(f"EC2 {iid}: volume {vol['VolumeId']} chiffre", vol["Encrypted"])


def audit_trail(ct):
    trails = ct.describe_trails()["trailList"]
    check("CloudTrail: au moins un trail", bool(trails))
    for t in trails:
        status = ct.get_trail_status(Name=t["TrailARN"])
        check(f"CloudTrail {t['Name']}: journalisation active", status.get("IsLogging", False))
        check(f"CloudTrail {t['Name']}: validation des fichiers", t.get("LogFileValidationEnabled", False))


def audit_guardduty(gd):
    ids = gd.list_detectors()["DetectorIds"]
    ok = bool(ids) and gd.get_detector(DetectorId=ids[0])["Status"] == "ENABLED"
    check("GuardDuty: active", ok)


def audit_config(cfg):
    rec = cfg.describe_configuration_recorder_status()["ConfigurationRecordersStatus"]
    check("AWS Config: enregistrement actif", bool(rec) and rec[0].get("recording", False))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--project", default="medicare-tunis")
    p.add_argument("--region", default="us-east-1")
    p.add_argument("--json", help="ecrire le rapport JSON dans ce fichier")
    a = p.parse_args()

    s = boto3.session.Session(region_name=a.region)
    safe(lambda: audit_s3(s.client("s3"), a.project), "S3")
    safe(lambda: audit_ec2(s.client("ec2"), a.project), "EC2 / Security Groups")
    safe(lambda: audit_trail(s.client("cloudtrail")), "CloudTrail")
    safe(lambda: audit_guardduty(s.client("guardduty")), "GuardDuty")
    safe(lambda: audit_config(s.client("config")), "AWS Config")

    width = max(len(r["check"]) for r in results) + 2
    for r in results:
        icon = {"PASS": "[ OK ]", "FAIL": "[FAIL]", "SKIP": "[SKIP]"}[r["status"]]
        print(f"{icon} {r['check']:<{width}} {r['detail']}")
    fails = sum(r["status"] == "FAIL" for r in results)
    print(f"\nResume : {sum(r['status']=='PASS' for r in results)} conformes, {fails} ecarts, "
          f"{sum(r['status']=='SKIP' for r in results)} ignores")
    if a.json:
        with open(a.json, "w") as f:
            json.dump(results, f, indent=2, ensure_ascii=False)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
