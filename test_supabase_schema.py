#!/usr/bin/env python3
"""
Test script to verify Supabase connection and schema
"""
import os
import json
from supabase import create_client, Client

# Configuration
SUPABASE_URL = os.environ.get("SUPABASE_URL", "https://ufamochcgwxqwhbzetnz.supabase.co")
SUPABASE_KEY = os.environ.get("SUPABASE_KEY", "")

if not SUPABASE_KEY:
    print("ERROR: SUPABASE_KEY environment variable not set")
    exit(1)

# Connect to Supabase
supabase: Client = create_client(SUPABASE_URL, SUPABASE_KEY)

print("✓ Connected to Supabase")

# Test 1: Check tresorerie_comptes table
try:
    result = supabase.table('tresorerie_comptes').select('*').limit(1).execute()
    print(f"✓ tresorerie_comptes table accessible")
except Exception as e:
    print(f"✗ Error accessing tresorerie_comptes: {e}")

# Test 2: Check tresorerie_mouvements table
try:
    result = supabase.table('tresorerie_mouvements').select('*').limit(1).execute()
    print(f"✓ tresorerie_mouvements table accessible")
except Exception as e:
    print(f"✗ Error accessing tresorerie_mouvements: {e}")

# Test 3: Check commandes_vente table
try:
    result = supabase.table('commandes_vente').select('*').limit(1).execute()
    print(f"✓ commandes_vente table accessible")
except Exception as e:
    print(f"✗ Error accessing commandes_vente: {e}")

# Test 4: Test RPC function
try:
    result = supabase.rpc('get_articles_localisation').execute()
    print(f"✓ RPC get_articles_localisation works")
except Exception as e:
    print(f"✗ Error calling RPC: {e}")

print("\nAll schema tests completed!")
