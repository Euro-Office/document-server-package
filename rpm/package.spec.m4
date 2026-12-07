dnl SPDX-FileCopyrightText: Euro-Office contributors
dnl Modified by Euro-Office contributors, see MODIFICATIONS.txt
include(variables.m4)
License: AGPL-3.0-only AND CC-BY-SA-4.0 AND Apache-2.0

ifelse('M4_DS_EXAMPLE_ENABLE', '1',
%define example 1,)
ifelse('M4_DS_ADMINPANEL_ENABLE', '1',
%define adminpanel 1,)
%define DS_PLUGIN_INSTALLATION M4_DS_PLUGIN_INSTALLATION
%define _package_summary defn(`RPM[Summary]')
%define _package_description defn(`RPM[Description]')

%global package_services M4_PACKAGE_SERVICES

%include requires.spec
%include vars.spec
%include common.spec
